// Implementation of elisa_llvm_partition_modules.h. The partition copy follows
// llvm::CloneModule, but creates only the globals and functions the partition reaches, and finds
// them through an index of the module, so it costs in proportion to the partition rather than to
// the module.
#include "elisa_llvm_partition_modules.h"

#include <llvm/ADT/DenseMap.h>
#include <llvm/ADT/DenseSet.h>
#include <llvm/ADT/SmallVector.h>
#include <llvm/ADT/StringRef.h>
#include <llvm/Bitcode/BitcodeWriter.h>
#include <llvm/IR/Constants.h>
#include <llvm/IR/Function.h>
#include <llvm/IR/GlobalVariable.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/Metadata.h>
#include <llvm/IR/Module.h>
#include <llvm/Support/SHA256.h>
#include <llvm/Support/raw_ostream.h>
#include <llvm/Transforms/Utils/Cloning.h>
#include <llvm/Transforms/Utils/ValueMapper.h>

#include <algorithm>
#include <memory>
#include <vector>

using namespace llvm;

// The module's globals, then its functions, each in the module's order, and the place of each.
struct ElisaOpaquePartitionSource {
  explicit ElisaOpaquePartitionSource(const Module &module) : module(module) {
    for (const GlobalVariable &global : module.globals()) values.push_back(&global);
    global_count = values.size();
    for (const Function &function : module) values.push_back(&function);
    places.reserve(values.size());
    for (size_t place = 0; place < values.size(); ++place) places[values[place]] = static_cast<uint32_t>(place);
  }

  const Module &module;
  std::vector<const GlobalObject *> values;
  size_t global_count = 0;
  DenseMap<const GlobalValue *, uint32_t> places;
};

namespace {

// Which of the module's globals and functions the partition holds, and how: found by
// following references from the definitions it always holds.
class PartitionReach {
public:
  PartitionReach(const ElisaOpaquePartitionSource &source, const uint8_t *globals, const uint8_t *functions)
      : source_(source), globals_(globals), functions_(functions), held_(source.values.size(), Absent) {}

  // Follow everything reachable from the definitions marked Define and from the module's
  // named metadata. False when the partition cannot be copied: a block address of a function
  // it only declares.
  bool walk() {
    for (size_t place = 0; place < source_.values.size(); ++place)
      if (requested(place) == ElisaPartitionDefine && !source_.values[place]->isDeclaration()) include(place);
    for (const NamedMDNode &named : source_.module.named_metadata())
      for (const MDNode *node : named.operands()) visit_metadata(node);
    while (!pending_.empty()) {
      const uint32_t place = pending_.pop_back_val();
      const GlobalValue *value = source_.values[place];
      SmallVector<std::pair<unsigned, MDNode *>, 4> attachments;
      if (const auto *global = dyn_cast<GlobalVariable>(value)) {
        global->getAllMetadata(attachments);
        if (defined(place)) visit_value(global->getInitializer());
      } else if (const auto *function = dyn_cast<Function>(value)) {
        function->getAllMetadata(attachments);
        if (defined(place)) visit_body(*function);
      }
      for (const auto &attachment : attachments) visit_metadata(attachment.second);
    }
    std::sort(included_.begin(), included_.end());
    for (const Function *function : block_address_targets_)
      if (!defined(source_.places.at(function))) return false;
    return true;
  }

  // The places of what the partition holds, in the module's order.
  const std::vector<uint32_t> &included() const { return included_; }
  bool defined(size_t place) const { return held_[place] == Defined; }
  bool imported(size_t place) const { return requested(place) == ElisaPartitionImport; }

private:
  enum Held : uint8_t { Absent, Declared, Defined };

  uint8_t requested(size_t place) const {
    return place < source_.global_count ? globals_[place] : functions_[place - source_.global_count];
  }

  void include(uint32_t place) {
    if (held_[place] != Absent) return;
    const bool is_defined = !source_.values[place]->isDeclaration() && requested(place) != ElisaPartitionDeclare;
    held_[place] = is_defined ? Defined : Declared;
    included_.push_back(place);
    pending_.push_back(place);
  }

  void visit_body(const Function &function) {
    if (function.hasPersonalityFn()) visit_value(function.getPersonalityFn());
    if (function.hasPrefixData()) visit_value(function.getPrefixData());
    if (function.hasPrologueData()) visit_value(function.getPrologueData());
    SmallVector<std::pair<unsigned, MDNode *>, 4> attachments;
    for (const BasicBlock &block : function) {
      for (const Instruction &instruction : block) {
        for (const Value *operand : instruction.operands()) visit_value(operand);
        attachments.clear();
        instruction.getAllMetadata(attachments);
        for (const auto &attachment : attachments) visit_metadata(attachment.second);
      }
    }
  }

  void visit_value(const Value *value) {
    if (const auto *global = dyn_cast<GlobalValue>(value)) {
      include(source_.places.at(global));
      return;
    }
    if (const auto *wrapped = dyn_cast<MetadataAsValue>(value)) {
      visit_metadata(wrapped->getMetadata());
      return;
    }
    const auto *constant = dyn_cast<Constant>(value);
    if (!constant || isa<ConstantData>(constant) || !constants_.insert(constant).second) return;
    if (const auto *address = dyn_cast<BlockAddress>(constant)) block_address_targets_.push_back(address->getFunction());
    for (const Value *operand : constant->operands()) visit_value(operand);
  }

  void visit_metadata(const Metadata *metadata) {
    if (!metadata || !metadata_.insert(metadata).second) return;
    if (const auto *wrapped = dyn_cast<ValueAsMetadata>(metadata)) {
      visit_value(wrapped->getValue());
      return;
    }
    if (const auto *node = dyn_cast<MDNode>(metadata))
      for (const MDOperand &operand : node->operands()) visit_metadata(operand.get());
  }

  const ElisaOpaquePartitionSource &source_;
  const uint8_t *globals_;
  const uint8_t *functions_;
  std::vector<uint8_t> held_;
  std::vector<uint32_t> included_;
  DenseSet<const Constant *> constants_;
  DenseSet<const Metadata *> metadata_;
  SmallVector<uint32_t, 64> pending_;
  SmallVector<const Function *, 4> block_address_targets_;
};

void copy_comdat(GlobalObject *copy, const GlobalObject *original) {
  const Comdat *comdat = original->getComdat();
  if (!comdat) return;
  Comdat *copied = copy->getParent()->getOrInsertComdat(comdat->getName());
  copied->setSelectionKind(comdat->getSelectionKind());
  copy->setComdat(copied);
}

}  // namespace

extern "C" {

ElisaPartitionSourceRef ElisaLLVMCreatePartitionSource(LLVMModuleRef module) {
  const Module &source = *unwrap(module);
  if (!source.alias_empty() || !source.ifunc_empty()) return nullptr;
  return new ElisaOpaquePartitionSource(source);
}

void ElisaLLVMDisposePartitionSource(ElisaPartitionSourceRef source) { delete source; }

LLVMModuleRef ElisaLLVMClonePartition(ElisaPartitionSourceRef indexed, const uint8_t *globals, size_t global_count,
                                      const uint8_t *functions, size_t function_count) {
  if (indexed->global_count != global_count || indexed->values.size() - global_count != function_count) return nullptr;
  const Module &source = indexed->module;
  PartitionReach reach(*indexed, globals, functions);
  if (!reach.walk()) return nullptr;
  const std::vector<uint32_t> &included = reach.included();
  const auto first_function = std::lower_bound(included.begin(), included.end(), global_count);

  auto partition = std::make_unique<Module>(source.getModuleIdentifier(), source.getContext());
  partition->setSourceFileName(source.getSourceFileName());
  partition->setDataLayout(source.getDataLayout());
  partition->setTargetTriple(source.getTargetTriple());
  partition->setModuleInlineAsm(source.getModuleInlineAsm());

  // Every value first, in the module's order, so initializers and bodies can refer to any.
  ValueToValueMapTy map;
  for (auto place = included.begin(); place != first_function; ++place) {
    const auto &global = *cast<GlobalVariable>(indexed->values[*place]);
    auto *copy = new GlobalVariable(*partition, global.getValueType(), global.isConstant(), global.getLinkage(),
                                    nullptr, global.getName(), nullptr, global.getThreadLocalMode(),
                                    global.getType()->getAddressSpace());
    copy->copyAttributesFrom(&global);
    map[&global] = copy;
  }
  for (auto place = first_function; place != included.end(); ++place) {
    const auto &function = *cast<Function>(indexed->values[*place]);
    Function *copy = Function::Create(cast<FunctionType>(function.getValueType()), function.getLinkage(),
                                      function.getAddressSpace(), function.getName(), partition.get());
    copy->copyAttributesFrom(&function);
    map[&function] = copy;
  }

  for (auto place = included.begin(); place != first_function; ++place) {
    const auto &global = *cast<GlobalVariable>(indexed->values[*place]);
    auto *copy = cast<GlobalVariable>(map[&global]);
    SmallVector<std::pair<unsigned, MDNode *>, 1> attachments;
    global.getAllMetadata(attachments);
    for (const auto &attachment : attachments)
      copy->addMetadata(attachment.first, *MapMetadata(attachment.second, map));
    if (global.isDeclaration()) continue;
    if (!reach.defined(*place)) {
      copy->setLinkage(GlobalValue::ExternalLinkage);
      continue;
    }
    copy->setInitializer(MapValue(global.getInitializer(), map));
    copy_comdat(copy, &global);
    if (reach.imported(*place)) copy->setLinkage(GlobalValue::AvailableExternallyLinkage);
  }

  for (auto place = first_function; place != included.end(); ++place) {
    const auto &function = *cast<Function>(indexed->values[*place]);
    auto *copy = cast<Function>(map[&function]);
    if (function.isDeclaration() || !reach.defined(*place)) {
      SmallVector<std::pair<unsigned, MDNode *>, 1> attachments;
      function.getAllMetadata(attachments);
      for (const auto &attachment : attachments)
        copy->addMetadata(attachment.first, *MapMetadata(attachment.second, map));
      if (!function.isDeclaration()) {
        copy->setLinkage(GlobalValue::ExternalLinkage);
        copy->setPersonalityFn(nullptr);
      }
      continue;
    }
    Function::arg_iterator copied_argument = copy->arg_begin();
    for (const Argument &argument : function.args()) {
      copied_argument->setName(argument.getName());
      map[&argument] = &*copied_argument++;
    }
    SmallVector<ReturnInst *, 8> returns;
    CloneFunctionInto(copy, &function, map, CloneFunctionChangeType::ClonedModule, returns);
    if (function.hasPersonalityFn()) copy->setPersonalityFn(MapValue(function.getPersonalityFn(), map));
    copy_comdat(copy, &function);
    if (reach.imported(*place)) copy->setLinkage(GlobalValue::AvailableExternallyLinkage);
  }

  for (const NamedMDNode &named : source.named_metadata()) {
    NamedMDNode *copy = partition->getOrInsertNamedMetadata(named.getName());
    for (const MDNode *node : named.operands()) copy->addOperand(MapMetadata(node, map));
  }
  return wrap(partition.release());
}

void ElisaLLVMModuleDigest(LLVMModuleRef module, const char *recipe, size_t recipe_length, char *digest_hex) {
  SmallVector<char, 0> bitcode;
  raw_svector_ostream stream(bitcode);
  WriteBitcodeToFile(*unwrap(module), stream, /*ShouldPreserveUseListOrder=*/true);
  SHA256 hasher;
  hasher.update(StringRef(recipe, recipe_length));
  hasher.update(StringRef("", 1));
  hasher.update(StringRef(bitcode.data(), bitcode.size()));
  const std::array<uint8_t, 32> digest = hasher.final();
  static const char hex_digits[] = "0123456789abcdef";
  for (size_t position = 0; position < digest.size(); ++position) {
    digest_hex[2 * position] = hex_digits[digest[position] >> 4];
    digest_hex[2 * position + 1] = hex_digits[digest[position] & 15];
  }
  digest_hex[2 * digest.size()] = 0;
}

}

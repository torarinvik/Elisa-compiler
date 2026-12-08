// Implementation of elisa_llvm_partition_modules.h. The partition copy follows
// llvm::CloneModule, but creates only the globals and functions the partition reaches, so it
// costs in proportion to the partition rather than to the module.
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

#include <memory>

using namespace llvm;

namespace {

// Which of the module's globals and functions the partition holds, and how: found by
// following references from the definitions it always holds.
class PartitionReach {
public:
  PartitionReach(const Module &source, const uint8_t *globals, const uint8_t *functions) {
    size_t index = 0;
    for (const GlobalVariable &global : source.globals()) requested_[&global] = globals[index++];
    index = 0;
    for (const Function &function : source) requested_[&function] = functions[index++];
  }

  // Follow everything reachable from the definitions marked Define and from the module's
  // named metadata. False when the partition cannot be copied: a block address of a function
  // it only declares.
  bool walk(const Module &source) {
    for (const GlobalVariable &global : source.globals())
      if (!global.isDeclaration() && requested_[&global] == ElisaPartitionDefine) include(&global);
    for (const Function &function : source)
      if (!function.isDeclaration() && requested_[&function] == ElisaPartitionDefine) include(&function);
    for (const NamedMDNode &named : source.named_metadata())
      for (const MDNode *node : named.operands()) visit_metadata(node);
    while (!pending_.empty()) {
      const GlobalValue *value = pending_.pop_back_val();
      SmallVector<std::pair<unsigned, MDNode *>, 4> attachments;
      if (const auto *global = dyn_cast<GlobalVariable>(value)) {
        global->getAllMetadata(attachments);
        if (defined_.contains(global)) visit_value(global->getInitializer());
      } else if (const auto *function = dyn_cast<Function>(value)) {
        function->getAllMetadata(attachments);
        if (defined_.contains(function)) visit_body(*function);
      }
      for (const auto &attachment : attachments) visit_metadata(attachment.second);
    }
    for (const Function *function : block_address_targets_)
      if (!defined_.contains(function)) return false;
    return true;
  }

  bool included(const GlobalValue *value) const { return included_.contains(value); }
  bool defined(const GlobalValue *value) const { return defined_.contains(value); }
  bool imported(const GlobalValue *value) const {
    auto found = requested_.find(value);
    return found != requested_.end() && found->second == ElisaPartitionImport;
  }

private:
  void include(const GlobalValue *value) {
    if (!included_.insert(value).second) return;
    auto found = requested_.find(value);
    const uint8_t request = found == requested_.end() ? ElisaPartitionDeclare : found->second;
    if (!value->isDeclaration() && request != ElisaPartitionDeclare) defined_.insert(value);
    pending_.push_back(value);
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
      include(global);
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

  DenseMap<const GlobalValue *, uint8_t> requested_;
  DenseSet<const GlobalValue *> included_;
  DenseSet<const GlobalValue *> defined_;
  DenseSet<const Constant *> constants_;
  DenseSet<const Metadata *> metadata_;
  SmallVector<const GlobalValue *, 64> pending_;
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

LLVMModuleRef ElisaLLVMClonePartition(LLVMModuleRef module, const uint8_t *globals, size_t global_count,
                                      const uint8_t *functions, size_t function_count) {
  const Module &source = *unwrap(module);
  if (!source.alias_empty() || !source.ifunc_empty()) return nullptr;
  if (static_cast<size_t>(std::distance(source.global_begin(), source.global_end())) != global_count ||
      static_cast<size_t>(std::distance(source.begin(), source.end())) != function_count)
    return nullptr;
  PartitionReach reach(source, globals, functions);
  if (!reach.walk(source)) return nullptr;

  auto partition = std::make_unique<Module>(source.getModuleIdentifier(), source.getContext());
  partition->setSourceFileName(source.getSourceFileName());
  partition->setDataLayout(source.getDataLayout());
  partition->setTargetTriple(source.getTargetTriple());
  partition->setModuleInlineAsm(source.getModuleInlineAsm());

  // Every value first, in the module's order, so initializers and bodies can refer to any.
  ValueToValueMapTy map;
  for (const GlobalVariable &global : source.globals()) {
    if (!reach.included(&global)) continue;
    auto *copy = new GlobalVariable(*partition, global.getValueType(), global.isConstant(), global.getLinkage(),
                                    nullptr, global.getName(), nullptr, global.getThreadLocalMode(),
                                    global.getType()->getAddressSpace());
    copy->copyAttributesFrom(&global);
    map[&global] = copy;
  }
  for (const Function &function : source) {
    if (!reach.included(&function)) continue;
    Function *copy = Function::Create(cast<FunctionType>(function.getValueType()), function.getLinkage(),
                                      function.getAddressSpace(), function.getName(), partition.get());
    copy->copyAttributesFrom(&function);
    map[&function] = copy;
  }

  for (const GlobalVariable &global : source.globals()) {
    if (!reach.included(&global)) continue;
    auto *copy = cast<GlobalVariable>(map[&global]);
    SmallVector<std::pair<unsigned, MDNode *>, 1> attachments;
    global.getAllMetadata(attachments);
    for (const auto &attachment : attachments)
      copy->addMetadata(attachment.first, *MapMetadata(attachment.second, map));
    if (global.isDeclaration()) continue;
    if (!reach.defined(&global)) {
      copy->setLinkage(GlobalValue::ExternalLinkage);
      continue;
    }
    copy->setInitializer(MapValue(global.getInitializer(), map));
    copy_comdat(copy, &global);
    if (reach.imported(&global)) copy->setLinkage(GlobalValue::AvailableExternallyLinkage);
  }

  for (const Function &function : source) {
    if (!reach.included(&function)) continue;
    auto *copy = cast<Function>(map[&function]);
    if (function.isDeclaration() || !reach.defined(&function)) {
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
    if (reach.imported(&function)) copy->setLinkage(GlobalValue::AvailableExternallyLinkage);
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

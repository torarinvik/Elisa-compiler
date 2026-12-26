/* C API for the partition object cache (codegen_parallel_emit_cache.elisa): copying one
 * partition out of a module, and the identity of a module's contents.
 */
#ifndef ELISA_LLVM_PARTITION_MODULES_H
#define ELISA_LLVM_PARTITION_MODULES_H

#include <llvm-c/Core.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* What a partition copied out of a module holds of one of the module's definitions. A
 * partition holds what it defines as Define and whatever that refers to, through instruction
 * operands, initializers and metadata, as the other kinds below say. */
enum ElisaPartitionDefinition {
  /* Declared, with external linkage, when the partition refers to it. */
  ElisaPartitionDeclare = 0,
  /* Defined, as in the module, always. */
  ElisaPartitionDefine = 1,
  /* Defined with available_externally linkage when the partition refers to it: there for the
   * optimiser to read or inline, and emitted by another partition. */
  ElisaPartitionImport = 2,
  /* Defined, as in the module, when the partition refers to it: a local constant every
   * partition may have its own copy of. */
  ElisaPartitionCopy = 3,
};

/* A module that partitions are copied out of, with the place of each of its globals and
 * functions, so that a copy need not walk the module. */
typedef struct ElisaOpaquePartitionSource *ElisaPartitionSourceRef;

/* MODULE as such a source. It stays valid for as long as MODULE gains and loses no global and no
 * function. Null when MODULE has aliases or ifuncs, which a partition cannot declare. */
ElisaPartitionSourceRef ElisaLLVMCreatePartitionSource(LLVMModuleRef module);
void ElisaLLVMDisposePartitionSource(ElisaPartitionSourceRef source);

/* A new module in the context of SOURCE's module holding one partition of that, in its order and
 * with its names. GLOBALS[i] and FUNCTIONS[i] are an ElisaPartitionDefinition each, for the i-th
 * global variable and the i-th function; a declaration stays one. It holds what
 * llvm::CloneModule followed by deleting everything unreferenced would, but builds only that.
 * Null when the counts do not match the module's, or when a block address names a function that
 * the partition does not define. */
LLVMModuleRef ElisaLLVMClonePartition(ElisaPartitionSourceRef source, const uint8_t *globals, size_t global_count,
                                      const uint8_t *functions, size_t function_count);

/* Writes to DIGEST_HEX (65 bytes: 64 lowercase hex digits and a NUL) the SHA-256 of the
 * RECIPE_LENGTH bytes of RECIPE, a NUL, and MODULE's bitcode with use-list order, so two
 * modules that would optimise differently never share a digest. */
void ElisaLLVMModuleDigest(LLVMModuleRef module, const char *recipe, size_t recipe_length, char *digest_hex);

#ifdef __cplusplus
}
#endif

#endif

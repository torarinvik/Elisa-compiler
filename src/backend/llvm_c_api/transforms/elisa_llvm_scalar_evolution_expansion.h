/* C API for llvm::SCEVExpander, which LLVM's C API does not expose: a scalar evolution
 * expression of a function's analyses written out as instructions at a chosen point.
 */
#ifndef ELISA_LLVM_SCALAR_EVOLUTION_EXPANSION_H
#define ELISA_LLVM_SCALAR_EVOLUTION_EXPANSION_H

#include "../analysis/elisa_llvm_scalar_evolution_expressions.h"

#ifdef __cplusplus
extern "C" {
#endif

/* The value of EXPRESSION, computed by instructions placed before BEFORE
 * (SCEVExpander::expandCodeFor), or null when it cannot be computed there safely
 * (SCEVExpander::isSafeToExpandAt: a value that is not available at that point, or a
 * division by a value that may be zero) or is COULD_NOT_COMPUTE. The value has the
 * expression's own type. */
LLVMValueRef ElisaLLVMExpandScalarEvolution(ElisaFunctionAnalysesRef analyses,
                                            ElisaScalarEvolutionExpressionRef expression,
                                            LLVMValueRef before);

#ifdef __cplusplus
}
#endif

#endif

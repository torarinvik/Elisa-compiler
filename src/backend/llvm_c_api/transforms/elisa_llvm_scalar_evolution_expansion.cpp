// Implementation of elisa_llvm_scalar_evolution_expansion.h.
#include "elisa_llvm_scalar_evolution_expansion.h"
#include "../analysis/elisa_llvm_function_analyses.h"

#include <llvm/Analysis/ScalarEvolutionExpressions.h>
#include <llvm/IR/Instruction.h>
#include <llvm/Support/CBindingWrapping.h>
#include <llvm/Transforms/Utils/ScalarEvolutionExpander.h>

using namespace llvm;
using namespace elisa_llvm;

extern "C" {

LLVMValueRef ElisaLLVMExpandScalarEvolution(ElisaFunctionAnalysesRef analyses,
                                            ElisaScalarEvolutionExpressionRef expression,
                                            LLVMValueRef before) {
  const SCEV *Expression = reinterpret_cast<const SCEV *>(expression);
  auto *At = dyn_cast_or_null<Instruction>(unwrap(before));
  if (!At || isa<SCEVCouldNotCompute>(Expression)) return nullptr;
  ScalarEvolution &Evolution = unwrapAnalyses(analyses)->scalarEvolution();
  SCEVExpander Expander(Evolution, "elisa.expanded");
  if (!Expander.isSafeToExpandAt(Expression, At)) return nullptr;
  return wrap(Expander.expandCodeFor(Expression, Expression->getType(), At->getIterator()));
}

} // extern "C"

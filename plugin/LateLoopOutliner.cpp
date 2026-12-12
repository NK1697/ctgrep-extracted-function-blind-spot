// LateLoopOutliner: a minimal LLVM pass plugin that moves every top-level loop
// of selected functions into a new function, at the end of the middle-end
// (OptimizerLastEP). It reuses LLVM's own CodeExtractor (the utility behind
// BlockExtractor, HotColdSplitting and OpenMP outlining). It models what a
// late-scheduled obfuscator "function outlining" pass does (e.g. O-MVLL
// function_outline placed at the Last phase), without depending on any
// obfuscator.
//
// Usage: clang -fpass-plugin=LateLoopOutliner.so \
//              -mllvm -late-outline-funcs=poly_frommsg ...
#include "llvm/Analysis/LoopInfo.h"
#include "llvm/IR/Dominators.h"
#include "llvm/IR/Module.h"
#include "llvm/IR/PassManager.h"
#include "llvm/Passes/PassBuilder.h"
#include "llvm/Passes/PassPlugin.h"
#include "llvm/Support/CommandLine.h"
#include "llvm/Support/raw_ostream.h"
#include "llvm/Transforms/Utils/CodeExtractor.h"

using namespace llvm;

static cl::list<std::string>
    OutlineFuncs("late-outline-funcs", cl::CommaSeparated,
                 cl::desc("Functions whose top-level loops are outlined"));

namespace {
struct LateLoopOutliner : PassInfoMixin<LateLoopOutliner> {
  PreservedAnalyses run(Module &M, ModuleAnalysisManager &MAM) {
    auto &FAM =
        MAM.getResult<FunctionAnalysisManagerModuleProxy>(M).getManager();
    std::vector<Function *> Work;
    for (Function &F : M)
      if (!F.isDeclaration() &&
          std::find(OutlineFuncs.begin(), OutlineFuncs.end(), F.getName()) !=
              OutlineFuncs.end())
        Work.push_back(&F);
    bool Changed = false;
    for (Function *F : Work) {
      DominatorTree DT(*F);
      LoopInfo LI(DT);
      std::vector<SmallVector<BasicBlock *, 16>> Regions;
      for (Loop *L : LI.getTopLevelLoops())
        Regions.emplace_back(L->getBlocks().begin(), L->getBlocks().end());
      for (auto &R : Regions) {
        DominatorTree DT2(*F);
        CodeExtractorAnalysisCache CEAC(*F);
        CodeExtractor CE(R, &DT2, /*AggregateArgs=*/false, nullptr, nullptr,
                         nullptr, /*AllowVarArgs=*/false,
                         /*AllowAlloca=*/false, nullptr, "outlined");
        if (!CE.isEligible()) {
          errs() << "[LateLoopOutliner] region in " << F->getName()
                 << " not eligible\n";
          continue;
        }
        if (Function *NF = CE.extractCodeRegion(CEAC)) {
          NF->addFnAttr(Attribute::NoInline);
          errs() << "[LateLoopOutliner] " << F->getName() << " -> "
                 << NF->getName() << "\n";
          Changed = true;
        }
      }
      FAM.invalidate(*F, PreservedAnalyses::none());
    }
    return Changed ? PreservedAnalyses::none() : PreservedAnalyses::all();
  }
};
} // namespace

extern "C" LLVM_ATTRIBUTE_WEAK PassPluginLibraryInfo llvmGetPassPluginInfo() {
  return {LLVM_PLUGIN_API_VERSION, "LateLoopOutliner", "0.1",
          [](PassBuilder &PB) {
            PB.registerOptimizerLastEPCallback(
                [](ModulePassManager &MPM, OptimizationLevel) {
                  MPM.addPass(LateLoopOutliner());
                });
          }};
}

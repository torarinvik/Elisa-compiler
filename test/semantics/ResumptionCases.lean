import Resumption

open Resumption

-- Each installed handler has a distinct cleanup action. Generate the
-- expected cancellation prefix from the model's actual action trace.
def emitCase (effects : List Nat) (op ticket : Nat) : IO Unit := do
  let frames := effects.zipIdx.map fun (e,i) => Frame.mk e [i]
  let initial := State.running 0 frames
  let suspended := run initial [.request op]
  let count := match suspended with
    | some (.suspended _ inner _) => inner.length
    | _ => 0
  let resumed := run initial [.request op, .resume ticket]
  let cancelled := run initial [.request op, .cancel ticket]
  let actions := match cancelled with
    | some (.closed _ xs _) => xs
    | _ => []
  unless actions == List.range actions.length do
    throw (IO.userError "model cleanup order differs from stack order")
  let generation := match resumed with
    | some (.running n _) => n
    | _ => 0
  let values := String.intercalate ", " (effects.map toString)
  IO.println s!"        return 1 if not check([{values}], {op}, {ticket}, {count}, {generation}, {actions.length})"

def main : IO Unit := do
  IO.println "def main() -> i64 can[Abort.Panic]:"
  IO.println "    can Abort.Panic:"
  for a in [1,2] do
    for b in [1,2] do
      for c in [1,2] do
        for op in [1,2,3] do
          for ticket in [0,1] do
            emitCase [a,b,c] op ticket
  IO.println "    0"

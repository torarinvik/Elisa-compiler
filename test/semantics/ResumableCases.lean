import Resumption

open Resumption

/-
Cases for resumable_effect_checks.elisa. A computation DEPTH frames deep that is
cancelled at operation LIMIT has the frames of steps 0..LIMIT live, innermost first,
below the handler's own frame. Each user frame's cleanup is the mark of its value
(step + 1); the handler frame registers none. The expected destructor order is the
cleanup list the model's `cancel` dispatches, read as decimal digits.
-/
def handlerEffect : Nat := 0
def userEffect : Nat := 1

def liveStack (limit : Nat) : Stack :=
  (List.range (limit + 1)).reverse.map (fun step => Frame.mk userEffect [step + 1]) ++
    [Frame.mk handlerEffect []]

def cancelledCleanup (limit : Nat) : Option (List Nat) :=
  match run (.running 0 (liveStack limit)) [.request handlerEffect, .cancel 0] with
  | some (.closed _ actions _) => some actions
  | _ => none

def digits (actions : List Nat) : Nat :=
  actions.foldl (fun trace mark => trace * 10 + mark) 0

def main : IO Unit := do
  IO.println "def main() -> i64:"
  for depth in [1, 2, 3, 4, 5] do
    for limit in List.range depth do
      match cancelledCleanup limit with
      | some actions =>
        -- The model must agree with the one-shot reading: a second cancel is refused.
        unless run (.running 0 (liveStack limit)) [.request handlerEffect, .cancel 0, .cancel 1] == none do
          throw (IO.userError "model accepted a second cancellation")
        IO.println s!"    return {depth * 10 + limit} if not (check({depth}, {limit}, {digits actions}, -1) can Global\{Read,Write})"
      | none => throw (IO.userError s!"model refused cancellation at {limit}")
  IO.println "    0"

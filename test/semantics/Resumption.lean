/-
Executable control semantics for a single delimited computation.
Run with lean test/semantics/Resumption.lean.

The stack is innermost first. A frame identifies an installed handler and
its already registered deferred actions in unwind order. Tokens are logical
generations local to this machine, not runtime addresses. We assume sequential
exclusive access, distinct registrations and terminating deferred actions.
The model records cleanup obligations dispatched, not their external effects.
-/
namespace Resumption

structure Frame where
  effect : Nat
  cleanup : List Nat
  deriving DecidableEq, Repr

abbrev Stack := List Frame

-- Include the matching handler in the saved prefix (deep handling).
def split (op : Nat) : Stack → Option (Stack × Stack)
  | [] => none
  | f :: rest =>
    if f.effect = op then some ([f], rest)
    else (split op rest).map fun (inner, outer) => (f :: inner, outer)

theorem restoreScope {op : Nat} {stack inner outer : Stack}
    (h : split op stack = some (inner, outer)) : inner ++ outer = stack := by
  induction stack generalizing inner with
  | nil => simp [split] at h
  | cons f rest ih =>
    simp only [split] at h
    split at h
    · cases h
      rfl
    · cases e : split op rest with
      | none => simp [e] at h
      | some pair =>
        obtain ⟨xs, ys⟩ := pair
        simp [e] at h
        obtain ⟨rfl, rfl⟩ := h
        simp [ih e]

inductive State where
  | running (generation : Nat) (stack : Stack)
  | suspended (generation : Nat) (inner outer : Stack)
  | closed (generation : Nat) (cleanup : List Nat) (outer : Stack)
  deriving DecidableEq, Repr

def generation : State → Nat
  | .running n _ | .suspended n _ _ | .closed n _ _ => n

inductive Event where
  | request (op : Nat)
  | resume (ticket : Nat)
  | cancel (ticket : Nat)

def step : State → Event → Option State
  | .running n stack, .request op =>
    (split op stack).map fun (inner, outer) => .suspended n inner outer
  | .suspended n inner outer, .resume t =>
    if t = n then some (.running (n + 1) (inner ++ outer)) else none
  | .suspended n inner outer, .cancel t =>
    if t = n then some (.closed (n + 1) (inner.flatMap Frame.cleanup) outer) else none
  | _, _ => none

def run (s : State) : List Event → Option State
  | [] => some s
  | e :: es => (step s e).bind fun next => run next es

theorem deepResume {op n : Nat} {stack inner outer : Stack}
    (h : split op stack = some (inner, outer)) :
    run (.running n stack) [.request op, .resume n] = some (.running (n+1) stack) := by
  simp [run, step, h, restoreScope h]

theorem monotoneStep {s t : State} {e : Event} (h : step s e = some t) :
    generation s ≤ generation t := by
  cases s <;> cases e <;> simp [step] at h
  · obtain ⟨a,b, _, rfl⟩ := h
    exact Nat.le_refl _
  all_goals
    obtain ⟨_, rfl⟩ := h
    exact Nat.le_succ _

theorem monotoneRun {s t : State} {es : List Event} (h : run s es = some t) :
    generation s ≤ generation t := by
  induction es generalizing s with
  | nil => cases h; exact Nat.le_refl _
  | cons e es ih =>
    simp only [run, Option.bind_eq_some_iff] at h
    obtain ⟨_, hstep, hrun⟩ := h
    exact Nat.le_trans (monotoneStep hstep) (ih hrun)

-- Even after arbitrarily many subsequent suspensions, neither use is legal.
theorem oneShot {n : Nat} {inner outer : Stack} {es : List Event} {t : State}
    (h : run (.suspended n inner outer) (.resume n :: es) = some t) :
    step t (.resume n) = none ∧ step t (.cancel n) = none := by
  simp only [run, step, ite_true, Option.bind_some] at h
  have bound := monotoneRun h
  cases t with
  | suspended m a b =>
    change n + 1 ≤ m at bound
    simp [step, Nat.ne_of_lt bound]
  | _ => exact ⟨rfl, rfl⟩

theorem cancelOnce (n : Nat) (inner outer : Stack) (e : Event) :
    step (.suspended n inner outer) (.cancel n) =
      some (.closed (n+1) (inner.flatMap Frame.cleanup) outer) ∧
    run (.suspended n inner outer) [.cancel n, e] = none := by
  cases e <;> simp [run, step]

-- Cancellation dispatches exactly the prefix owed by the delimiter.
-- Together with the surviving outer obligations it accounts for the
-- entire pre-suspension stack, including multiplicities and order.
theorem cleanupConservation {n op : Nat} {stack outer : Stack} {actions : List Nat}
    (h : run (.running n stack) [.request op, .cancel n] =
      some (.closed (n+1) actions outer)) :
    actions ++ outer.flatMap Frame.cleanup = stack.flatMap Frame.cleanup := by
  cases e : split op stack with
  | none => simp [run, step, e] at h
  | some pair =>
    obtain ⟨a,b⟩ := pair
    simp [run, step, e] at h
    obtain ⟨rfl, rfl⟩ := h
    rw [← restoreScope e, List.flatMap_append]

private def nested : Stack := [⟨2,[4,3]⟩, ⟨1,[2]⟩, ⟨1,[1]⟩]
example : run (.running 0 nested) [.request 1, .cancel 0] =
    some (.closed 1 [4,3,2] [⟨1,[1]⟩]) := by decide
example : run (.running 0 nested) [.request 1, .resume 0, .request 2, .resume 0] =
    none := by decide
end Resumption

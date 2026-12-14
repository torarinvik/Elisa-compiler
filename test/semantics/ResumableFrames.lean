/-
The frame protocol of the resumable lowering (src/backend/llvm_passes/resumable).
Run with lean test/semantics/ResumableFrames.lean.

A delimiter holds the chain of live coroutine frames, innermost first. Entering a
resumable function allocates a fresh frame and pushes it; finishing pops the top
frame and releases it; the driver only ever resumes the top frame; cancellation
releases every live frame, innermost first, and leaves the chain empty; so does a
failure of a fallible root, whose error the installation raises once the frames
are released. Frames are
numbered in allocation order. `released` lists releases in the order they happen.
-/
namespace ResumableFrames

structure Delimiter where
  next : Nat
  chain : List Nat
  released : List Nat
  deriving DecidableEq, Repr

inductive Event where
  | enter
  | finish
  | cancel
  | fail

def step (d : Delimiter) : Event → Option Delimiter
  | .enter => some ⟨d.next + 1, d.next :: d.chain, d.released⟩
  | .finish =>
    match d.chain with
    | [] => none
    | top :: rest => some ⟨d.next, rest, d.released ++ [top]⟩
  | .cancel => some ⟨d.next, [], d.released ++ d.chain⟩
  | .fail => some ⟨d.next, [], d.released ++ d.chain⟩

def run (d : Delimiter) : List Event → Option Delimiter
  | [] => some d
  | e :: es => (step d e).bind fun next => run next es

-- The driver resumes the top of the chain: the innermost suspended frame.
def resumed (d : Delimiter) : Option Nat := d.chain.head?

def start : Delimiter := ⟨0, [], []⟩

-- Every frame ever allocated is either still live or released, once.
def Accounted (d : Delimiter) : Prop := (d.released ++ d.chain).Perm (List.range d.next)

theorem startAccounted : Accounted start := by
  simp [Accounted, start]

theorem stepAccounted {d e : Delimiter} {event : Event}
    (h : step d event = some e) (hd : Accounted d) : Accounted e := by
  unfold Accounted at *
  cases event with
  | enter =>
    simp only [step, Option.some.injEq] at h
    subst h
    simp only [List.range_succ]
    exact List.perm_middle.trans (((List.perm_cons _).mpr hd).trans (List.perm_append_singleton _ _).symm)
  | finish =>
    simp only [step] at h
    split at h
    · cases h
    · rename_i top rest hchain
      simp only [Option.some.injEq] at h
      subst h
      simpa [hchain] using hd
  | cancel =>
    simp only [step, Option.some.injEq] at h
    subst h
    simpa using hd
  | fail =>
    simp only [step, Option.some.injEq] at h
    subst h
    simpa using hd

theorem runAccounted {d e : Delimiter} {events : List Event}
    (h : run d events = some e) (hd : Accounted d) : Accounted e := by
  induction events generalizing d with
  | nil => cases h; exact hd
  | cons event events ih =>
    simp only [run, Option.bind_eq_some_iff] at h
    obtain ⟨middle, hstep, hrun⟩ := h
    exact ih hrun (stepAccounted hstep hd)

-- Once the chain is empty, after the last finish or a cancellation, every allocated
-- frame has been released exactly once: no leak and no double release.
theorem releasedOnce {e : Delimiter} {events : List Event}
    (h : run start events = some e) (empty : e.chain = []) :
    e.released.Perm (List.range e.next) ∧ e.released.Nodup := by
  have accounted := runAccounted h startAccounted
  unfold Accounted at accounted
  rw [empty, List.append_nil] at accounted
  exact ⟨accounted, accounted.nodup_iff.mpr (List.nodup_range)⟩

-- Cancellation releases the live chain innermost first and nothing else.
theorem cancelReleasesChain (d : Delimiter) :
    step d .cancel = some ⟨d.next, [], d.released ++ d.chain⟩ := rfl

-- A failing fallible root releases the live chain as cancellation does, so by
-- `releasedOnce` every frame of a failed computation is released exactly once.
theorem failReleasesChain (d : Delimiter) :
    step d .fail = some ⟨d.next, [], d.released ++ d.chain⟩ := rfl

-- Live frames are distinct, so the frame the driver resumes is live exactly once.
theorem chainNodup {e : Delimiter} {events : List Event}
    (h : run start events = some e) : e.chain.Nodup := by
  have accounted := runAccounted h startAccounted
  exact (List.nodup_append.mp (accounted.nodup_iff.mpr List.nodup_range)).2.1

-- Live frames are ordered newest first, below every frame not yet allocated, so frames
-- are released in reverse allocation order: a stack (LIFO) arena can hold them.
def Ordered (d : Delimiter) : Prop := d.chain.Pairwise (· > ·) ∧ ∀ f ∈ d.chain, f < d.next

theorem stepOrdered {d e : Delimiter} {event : Event}
    (h : step d event = some e) (hd : Ordered d) : Ordered e := by
  obtain ⟨sorted, below⟩ := hd
  cases event with
  | enter =>
    simp only [step, Option.some.injEq] at h
    subst h
    refine ⟨List.pairwise_cons.mpr ⟨fun f hf => below f hf, sorted⟩, ?_⟩
    intro f hf
    simp only [List.mem_cons] at hf
    rcases hf with rfl | hf
    · exact Nat.lt_succ_self _
    · exact Nat.lt_succ_of_lt (below f hf)
  | finish =>
    simp only [step] at h
    split at h
    · cases h
    · rename_i top rest hchain
      simp only [Option.some.injEq] at h
      subst h
      rw [hchain] at sorted below
      exact ⟨(List.pairwise_cons.mp sorted).2, fun f hf => below f (List.mem_cons_of_mem _ hf)⟩
  | cancel =>
    simp only [step, Option.some.injEq] at h
    subst h
    exact ⟨List.Pairwise.nil, fun f hf => by simp at hf⟩
  | fail =>
    simp only [step, Option.some.injEq] at h
    subst h
    exact ⟨List.Pairwise.nil, fun f hf => by simp at hf⟩

theorem runOrdered {d e : Delimiter} {events : List Event}
    (h : run d events = some e) (hd : Ordered d) : Ordered e := by
  induction events generalizing d with
  | nil => cases h; exact hd
  | cons event events ih =>
    simp only [run, Option.bind_eq_some_iff] at h
    obtain ⟨middle, hstep, hrun⟩ := h
    exact ih hrun (stepOrdered hstep hd)

-- A finishing frame is the most recently allocated live frame.
theorem finishReleasesNewest {e : Delimiter} {events : List Event} {top : Nat} {rest : List Nat}
    (h : run start events = some e) (hchain : e.chain = top :: rest) :
    ∀ f ∈ rest, f < top := by
  have ordered := (runOrdered h ⟨List.Pairwise.nil, fun f hf => by simp [start] at hf⟩).1
  rw [hchain] at ordered
  exact fun f hf => (List.pairwise_cons.mp ordered).1 f hf

-- Two nested entries, a suspension at the inner one, then cancellation.
example : run start [.enter, .enter, .cancel] = some ⟨2, [], [1, 0]⟩ := by decide
-- The inner frame finishes first; the driver then resumes the outer one.
example : (run start [.enter, .enter, .finish]).bind resumed = some 0 := by decide
-- A failure at the inner of two frames releases both, innermost first.
example : run start [.enter, .enter, .fail] = some ⟨2, [], [1, 0]⟩ := by decide
end ResumableFrames

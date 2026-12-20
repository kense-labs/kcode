; TurnRouter's local state, abstracting nonempty IDs by nonzero reals.
; Track membership in the completed queue for one arbitrary ID q.
; Evictions can only remove membership. Zero is never completed.
(set-logic QF_LRA)
(declare-const active Real)
(declare-const id Real)
(declare-const q Real)
(declare-const completedQ Bool)
(declare-const completedId Bool)
(declare-const evictedQ Bool)
(assert (=> (= q id) (= completedQ completedId)))
(assert (=> (= q 0) (not completedQ)))
(assert (=> (= active q) (not completedQ)))
(define-fun eligible () Bool (and (distinct id 0) (not completedId)))
(define-fun valid ((a Real) (c Bool)) Bool (not (and (= a q) c)))
; note_started
(push)
(define-fun replace () Bool (and eligible (distinct active 0) (distinct active id)))
(assert (not (valid (ite eligible id active)
  (ite replace (or (= q active) (and completedQ (not evictedQ))) completedQ))))
(check-sat)
(pop)
; adopt_started
(push)
(assert (not (valid (ite (and eligible (= active 0)) id active) completedQ)))
(check-sat)
(pop)
; note_completed
(push)
(assert (not (valid (ite (= active id) 0.0 active)
  (ite (= id 0) completedQ (or (= q id) (and completedQ (not evictedQ)))))))
(check-sat)
(pop)

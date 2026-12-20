; Arbitrary project IDs with stable repository and creation metadata.
; Repository zero denotes no repository. Ranks include a common last rank for missing dates.
(set-logic QF_UFLIA)
(declare-fun repo (Int) Int)
(declare-fun created (Int) Int)
(declare-fun selected (Int) Bool)
(declare-const a Int)
(declare-const b Int)
(declare-const c Int)
(define-fun member ((p Int) (q Int)) Bool
  (or (= p q) (and (distinct (repo p) 0) (= (repo p) (repo q)))))
(push)
; Any checkout can serve as representative without changing the group.
(assert (member a b))
(assert (not (and (member a a) (member b a) (= (member a c) (member b c)))))
(check-sat)
(pop)
(define-fun earlier ((p Int) (q Int)) Bool
  (ite (= (created p) (created q)) (< p q) (< (created p) (created q))))
(push)
; Sorting by creation rank and then ID defines a strict total order.
(assert (not (and (not (earlier a a)) (= (distinct a b) (xor (earlier a b) (earlier b a)))
                  (=> (and (earlier a b) (earlier b c)) (earlier a c)))))
(check-sat)
(pop)
(declare-const multiple Bool)
(define-fun removeId ((q Int)) Bool
  (ite multiple (and (member a q) (selected q)) (= a q)))
(push)
; No selection, including stale selections from another repository, expands the group.
(assert (not (and (=> (removeId b) (member a b))
                  (=> (and (removeId b) (distinct a b)) (selected b))
                  (=> (and multiple (not (selected b))) (not (removeId b)))
                  (=> (not multiple) (removeId a)))))
(check-sat)
(pop)

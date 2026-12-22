--------------------------- MODULE KlangCapture ---------------------------
EXTENDS Naturals, TLC

\* One command, two independent pipes. Units are chunks, not bytes.
CONSTANTS STREAM_LIMIT, PIPE_CAPACITY, RETAIN_LIMIT, FAULT
Streams == {"stdout", "stderr"}
Zero == [s \in Streams |-> 0]
VARIABLES target, sent, seen, retained, state, owned, parse
vars == <<target, sent, seen, retained, state, owned, parse>>

Init ==
    /\ target \in [Streams -> 0..STREAM_LIMIT]
    /\ sent = Zero /\ seen = Zero /\ retained = Zero
    /\ state = "running" /\ owned = TRUE /\ parse = FALSE

Write(s) ==
    /\ sent[s] < target[s]
    /\ sent[s] - seen[s] < PIPE_CAPACITY
    /\ sent' = [sent EXCEPT ![s] = @ + 1]
    /\ UNCHANGED <<target, seen, retained, state, owned, parse>>

Read(s) ==
    /\ seen[s] < sent[s]
    /\ FAULT # "wait_first" \/ sent = target
    /\ seen' = [seen EXCEPT ![s] = @ + 1]
    /\ retained' = [retained EXCEPT ![s] =
          IF @ < RETAIN_LIMIT \/ FAULT = "unbounded" THEN @ + 1 ELSE @]
    /\ UNCHANGED <<target, sent, state, owned, parse>>

Reply ==
    /\ sent = target
    /\ FAULT = "early_reply" \/ seen = target
    /\ state' = "replied" /\ owned' = FALSE
    /\ parse' = (FAULT = "parse_prefix" \/ seen["stdout"] <= RETAIN_LIMIT)
    /\ UNCHANGED <<target, sent, seen, retained>>

Work ==
    /\ state = "running"
    /\ Reply \/ (\E s \in Streams : Write(s) \/ Read(s))

\* A timeout or I/O error can cancel a command. It need not occur.
Abort ==
    /\ state = "running"
    /\ state' = "cancelled" /\ owned' = (FAULT = "leak")
    /\ UNCHANGED <<target, sent, seen, retained, parse>>

Next == Work \/ Abort \/ (state # "running" /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(Work)

PrefixBound ==
    \A s \in Streams :
        retained[s] = IF seen[s] < RETAIN_LIMIT THEN seen[s] ELSE RETAIN_LIMIT
DrainedBeforeReply == state = "replied" => seen = target
CompleteJsonOnly == parse => seen["stdout"] <= RETAIN_LIMIT
Reaped == state # "running" => ~owned
Terminates == <>(state # "running")
=============================================================================

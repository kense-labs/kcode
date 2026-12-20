; Formal SMT model of KCode Orchestration (7-billet workflow), Built-in Skills (12 Kburn + klang),
; Default K Tech Stack / K Toolchain / klang MCP invariants, and UI lint gate.
; Checked by verification/desktop/models.py with Z3 (both premise feasibility and violation unsat).
(set-logic QF_LIA)

; 1. Orchestration 7-billet resolution: whenever at least one usable harness exists,
;    every billet resolves to an available harness and valid model (never dangling).
(declare-const availCount Int)
(declare-const overrideSet Bool)
(declare-const overrideHarness Int)
(declare-const overrideAvail Bool)
(declare-const fallbackHarness Int)
(declare-const fallbackAvail Bool)
(push)
(assert (and (>= availCount 1)
             (>= fallbackHarness 1)
             fallbackAvail
             (=> overrideSet (>= overrideHarness 1))))
(define-fun resolvedHarness () Int
  (ite (and overrideSet overrideAvail) overrideHarness fallbackHarness))
(define-fun resolvedAvail () Bool
  (ite (and overrideSet overrideAvail) overrideAvail fallbackAvail))
(assert (or (<= resolvedHarness 0) (not resolvedAvail)))
(check-sat)
(pop)

; 2. Orchestration stale/offline override fallback: an unavailable saved override
;    must fall back to the working default and never resolve to the offline harness.
(declare-const ovH Int)
(declare-const fbH Int)
(declare-const ovAvail Bool)
(declare-const fbAvail Bool)
(push)
(assert (and (>= ovH 1) (>= fbH 1) (distinct ovH fbH) (not ovAvail) fbAvail))
(define-fun chosen () Int (ite ovAvail ovH fbH))
(assert (or (= chosen ovH) (distinct chosen fbH)))
(check-sat)
(pop)

; 3. Orchestration harness switch clears stale model override so incompatible
;    cross-harness model IDs cannot persist.
(declare-const prevHarness Int)
(declare-const nextHarness Int)
(declare-const prevModel Int)
(push)
(assert (and (>= prevHarness 1) (>= nextHarness 1) (distinct prevHarness nextHarness) (> prevModel 0)))
(define-fun nextModel () Int (ite (= nextHarness prevHarness) prevModel 0))
(assert (distinct nextModel 0))
(check-sat)
(pop)

; 4. Orchestration custom-node count across all 7 billets (O/B/R/M/S/I/D) stays in [0, 7]
;    and equals 0 iff all 7 billets are in Auto mode.
(declare-const cO Int)
(declare-const cB Int)
(declare-const cR Int)
(declare-const cM Int)
(declare-const cS Int)
(declare-const cI Int)
(declare-const cD Int)
(push)
(assert (and (or (= cO 0) (= cO 1))
             (or (= cB 0) (= cB 1))
             (or (= cR 0) (= cR 1))
             (or (= cM 0) (= cM 1))
             (or (= cS 0) (= cS 1))
             (or (= cI 0) (= cI 1))
             (or (= cD 0) (= cD 1))))
(define-fun customTotal () Int (+ cO cB cR cM cS cI cD))
(define-fun allAuto () Bool (and (= cO 0) (= cB 0) (= cR 0) (= cM 0) (= cS 0) (= cI 0) (= cD 0)))
(assert (or (< customTotal 0) (> customTotal 7) (distinct (= customTotal 0) allAuto)))
(check-sat)
(pop)

; 5. Built-in skills bundle integrity: all 13 skills (12 Kburn + klang) are marked ready
;    only when the materialized digest equals the embedded compile-time digest.
(declare-const embeddedDigest Int)
(declare-const diskDigest Int)
(declare-const rematerialized Bool)
(declare-const materializedCount Int)
(push)
(assert (and (> embeddedDigest 0)
             (>= materializedCount 0)
             (=> rematerialized (and (= diskDigest embeddedDigest) (= materializedCount 13)))))
(define-fun skillsReady () Bool
  (and (= diskDigest embeddedDigest) (= materializedCount 13)))
(assert (and skillsReady (or (distinct diskDigest embeddedDigest) (distinct materializedCount 13))))
(check-sat)
(pop)

; 6. Built-in skills precedence & top-level scoping:
;    project(1) > user(2) > builtin(3); nested factory copies (depth > 1) are never registered.
(declare-const hasProject Bool)
(declare-const hasUser Bool)
(declare-const hasBuiltin Bool)
(declare-const entryDepth Int)
(push)
(assert (and hasBuiltin (>= entryDepth 1)))
(define-fun winningLayer () Int (ite hasProject 1 (ite hasUser 2 3)))
(define-fun registeredTopLevel () Bool (= entryDepth 1))
(assert (or (and hasProject (distinct winningLayer 1))
            (and (not hasProject) hasUser (distinct winningLayer 2))
            (and (not hasProject) (not hasUser) (distinct winningLayer 3))
            (and (> entryDepth 1) registeredTopLevel)))
(check-sat)
(pop)

; 7. Default K tech stack rule:
;    unspecified language in a fresh/K workspace selects K (stack=1);
;    explicit user language choice (userLang > 1) is always honored.
(declare-const userSpecifiedOther Bool)
(declare-const foreignRepo Bool)
(declare-const userLang Int)
(push)
(assert (and (=> userSpecifiedOther (> userLang 1))
             (=> (not userSpecifiedOther) (= userLang 0))))
(define-fun selectedStack () Int
  (ite userSpecifiedOther userLang (ite foreignRepo 2 1)))
(assert (or (and (not userSpecifiedOther) (not foreignRepo) (distinct selectedStack 1))
            (and userSpecifiedOther (distinct selectedStack userLang))))
(check-sat)
(pop)

; 8. K package dependency discipline (AGENTS.md no-vendor invariant):
;    k_project rejects vendor/copy actions (action=99) unconditionally.
(declare-const pkgAction Int)
(push)
(assert (or (= pkgAction 1) (= pkgAction 2) (= pkgAction 3) (= pkgAction 99)))
(define-fun actionAllowed () Bool (and (>= pkgAction 1) (<= pkgAction 3)))
(assert (and (= pkgAction 99) actionAllowed))
(check-sat)
(pop)

; 9. K toolchain resolution precedence & anti-shim-recursion:
;    candidate sources in order env(1) > bundled(2) > khome(3) > path(4);
;    cli-shim entries are filtered out so shims never exec themselves.
(declare-const envOk Bool)
(declare-const bundledOk Bool)
(declare-const khomeOk Bool)
(declare-const pathNonShimOk Bool)
(declare-const pathIsShim Bool)
(push)
(assert (or envOk bundledOk khomeOk pathNonShimOk))
(define-fun chosenSource () Int
  (ite envOk 1 (ite bundledOk 2 (ite khomeOk 3 (ite (and pathNonShimOk (not pathIsShim)) 4 0)))))
(define-fun chosenIsShim () Bool (and (= chosenSource 4) pathIsShim))
(assert (or chosenIsShim (and envOk (distinct chosenSource 1))
            (and (not envOk) bundledOk (distinct chosenSource 2))))
(check-sat)
(pop)

; 10. Built-in klang MCP attachment across all KCodeToolsMode values (0=Off, 1=ReadOnly, 2=Full)
;     and release UI gate rejecting any zgx lint finding.
(declare-const toolsMode Int)
(declare-const lintFindings Int)
(declare-const klangMcpConfigured Bool)
(push)
(assert (and (>= toolsMode 0) (<= toolsMode 2) (>= lintFindings 0) klangMcpConfigured))
(define-fun mcpAttached () Bool klangMcpConfigured)
(define-fun uiGatePassed () Bool (= lintFindings 0))
(assert (or (not mcpAttached) (and (> lintFindings 0) uiGatePassed)))
(check-sat)
(pop)

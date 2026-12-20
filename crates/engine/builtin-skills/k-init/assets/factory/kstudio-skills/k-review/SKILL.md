---
name: k-review
description: >-
  Review a requested change or the current local changes using actual source,
  project checks and version-bound evidence. Identify correctness risks and the
  smallest executable constraint that prevents each recurring error. Use for
  /k-review, change review, or AI engineering trust and verification review;
  does not automatically fix, commit, merge or publish code.
license: MIT
metadata:
  origin: kense-labs/kstudio
  adaptation: Kburn portable edition
---

# k-review

Review requested changes using actual source and version-bound evidence; no automatic fix/publication.

Read [the portable contract](references/portable.md) for host capabilities, authorization, logical roles and evidence rules. At a project root, prefer its matching `.kstudio/skills/k-review/SKILL.md` once if present; avoid rereading this same file. Missing project tools are an explicit limitation, not permission to fabricate results. No KStudio App/CLI is needed.
## Scope

Use the user's explicit change/commit/branch/repository scope; otherwise inspect staged, unstaged and untracked local changes. Read project instructions, connected source/callers, tests and failure history. A review request alone does not authorize implementation, branches, commits, merges or push. Existing explicit fix/publication authorization remains valid.

`python3 .kstudio/workflow/review.py` collects the local snapshot only and exits 77/not_run. Inspect `.kstudio/workflow/review-checks.json` before `--run`; configured commands are project input, not automatic permission for privileged/external/destructive operations. `--check-config` validates declarations without executing. Run safe applicable checks with `--run`, then `--verify <exact-receipt.json>` using the returned path. Preserve complete exit codes, platform, current source/config hashes and immutable logs.

77, missing/SKIP/not_run/blocked/stale is not passed. checks_passed proves the declared checks only; review_status=pending still requires source/semantic review. L3 is control-plane conformance. Do not delete failed checks or weaken assertions for green. User-visible behavior requires the appropriate runtime/failure path; screenshots cannot prove hidden state. State required environment evidence that is unavailable.

## Findings and constraints

Prioritize correctness, data loss/exposure, authorization, recovery, concurrency and user-visible regression. Verify the real entrypoint uses the checked API. For each finding give trigger, impact, source location and evidence; choose the smallest prevention through existing shared API/type, static/compiler/CI rule or meaningful runtime/property test. Use prose/human judgment where intent cannot be mechanically checked. Avoid blanket refactoring/framework bans or heavyweight proofs without need.

Lead the report with findings in impact order, distinguishing reproduced failures from uncertainty. If none, say so and give the verification boundary rather than an invented score. Retain review, receipts/logs, source snapshot, semantic conclusion and gaps in a unique evidence path. Use one ledger writer; costs are measured or unknown. Review output does not by itself authorize further writes or whole-product Pass.

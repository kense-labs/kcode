---
name: k-clean
description: >-
  Clean proven code defects, redundant implementations, dead code, temporary
  patches and confirmed junk using source review and verification evidence.
  Use for /k-clean, cleaning AI-generated code or repository clutter. Default
  to a concrete dry-run plan; apply only within the user's authorized scope,
  preserve user work and historical evidence, then re-verify affected behavior.
license: MIT
metadata:
  origin: kense-labs/kstudio
  adaptation: Kburn portable edition
---

# k-clean

Clean proven defects, redundancy, dead code and confirmed junk; default to a reviewable dry-run.

Read [the portable contract](references/portable.md) for host capabilities, authorization, logical roles and evidence rules. At a project root, prefer its matching `.kstudio/skills/k-clean/SKILL.md` once if present; avoid rereading this same file. Missing project tools are an explicit limitation, not permission to fabricate results. No KStudio App/CLI is needed.
Inspect source/callers, dynamic/config/public-interface references, prior failures and applicable checks. AI authorship, file size, comments or no text-search match alone do not prove safe deletion. For each candidate record exact path, evidence, risk, intended behavior and verification; uncertain candidates stay inspect/keep. Prefer a shared API/type/static constraint or a meaningful regression rejecting the actual defect.

The inventory helper `python3 .kstudio/workflow/clean-kstudio.py` produces a precise plan; it cannot prove semantic dead code. Apply only within existing execution authorization using `--apply --plan <reviewed-plan.json>`. It rechecks contents/Git status; stale/invalid plans stop. A request for a proposal alone does not authorize deletion. Actual product fixes use the assigned executor or permitted implementation phase, not a planning-only role.

Preserve user changes, secrets, third-party source, goals, lineage/timelines, historical evidence and their links. No private branch/worktree or history rewrite. After changes run behavior checks including the reproduced failure and retain a fresh verified review receipt. If skills changed, use safe skill sync and L3. Report kept candidates and unverified runtimes; do not claim measured savings or whole-product acceptance without evidence.

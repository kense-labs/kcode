---
name: k-status
description: >-
  Summarizes real project AI-eng progress from .kstudio (HEAD, STATUS, lineage,
  HOLD, evidence ready). Use when the user runs /k-status, or asks for sitrep,
  battle picture, wave status, seat dispatch/hold, or how far the wave is.
  Not for whole-project completion %. Use /k-progress for that. % is not Pass.
  Does not write business source.
license: MIT
metadata:
  origin: kense-labs/kstudio
  adaptation: Kburn portable edition
---

# k-status

Report current wave/task/role/evidence state. Whole-project completion percentage belongs to k-progress.

Read [the portable contract](references/portable.md) for host capabilities, authorization, logical roles and evidence rules. At a project root, prefer its matching `.kstudio/skills/k-status/SKILL.md` once if present; avoid rereading this same file. Missing project tools are an explicit limitation, not permission to fabricate results. No KStudio App/CLI is needed.
Run `python3 .kstudio/workflow/sitrep.py` at the project root. Read HEAD, current STATUS, lineage, task evidence/receipts and parked blockers. Prefer source-bound evidence over STATUS prose or chat claims. Do not use example role prompts as evidence of execution.

Lead with a concrete conclusion, then gaps (path/SHA), current responsibilities and verified/unverified state. Distinguish missing kit from missing product runtime. Reporting is read-only; do not assign a new campaign or change business source. State that checks/progress are not whole-product Pass. If tools are absent, report what can actually be inspected and point to k-init for authorized setup.

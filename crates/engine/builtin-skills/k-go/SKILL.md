---
name: k-go
description: >-
  Run /k-plan once, then complete every dispatched task in order in the same
  session. Use when the user runs /k-go, or asks to plan and immediately finish
  the wave, 规划后自动做完, or 一口气干完. Discussing or creating this skill does
  not authorize a product campaign by itself.
license: MIT
metadata:
  origin: kense-labs/kstudio
  adaptation: Kburn portable edition
---

# k-go

Plan once, then complete every authorized dispatched task in order in this session.

Read [the portable contract](references/portable.md) for host capabilities, authorization, logical roles and evidence rules. At a project root, prefer its matching `.kstudio/skills/k-go/SKILL.md` once if present; avoid rereading this same file. Missing project tools are an explicit limitation, not permission to fabricate results. No KStudio App/CLI is needed.
Discussing/creating this skill does not start a campaign. On invocation, read goals/source/lineage and use k-plan once to form a concrete bounded queue. Execute each item using actual available executors or explicit permitted sequential phases, verify observable acceptance, retain task evidence and continue until the queue is finished or a true prerequisite/limit prevents progress.

Do not stop at a plan, paste block or green diff while authorized work remains. Do not silently start a second global planning wave; overall-goal replanning is k-yolo. Conflicting writes are sequential. Use k-loop only for an explicitly authorized persistent task with finite limits. Reuse existing permissions but do not add destructive/external/publication rights. If a required executor/runtime is unavailable, retain its checkpoint and report the actual gap.

Report each finished/blocked task, real commands/evidence, semantic acceptance boundaries, unknown cost when unmeasured. Queue completion is not whole-product Pass.

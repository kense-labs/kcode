---
name: k-plan
description: >-
  Conductor next-step planning from .kstudio: elevate on planning request,
  first-principles hard goals, read prior short reports for lessons (P19),
  full-seat utilization, sitrep, conflict check, paste 发给 blocks. Use when
  the user runs /k-plan, or asks for next steps, plan, or how to continue the
  wave. Does not write business source; never paste 发给 O.
license: MIT
metadata:
  origin: kense-labs/kstudio
  adaptation: Kburn portable edition
---

# k-plan

Plan the whole project or next wave. For only one task use k-task.

Read [the portable contract](references/portable.md) for host capabilities, authorization, logical roles and evidence rules. At a project root, prefer its matching `.kstudio/skills/k-plan/SKILL.md` once if present; avoid rereading this same file. Missing project tools are an explicit limitation, not permission to fabricate results. No KStudio App/CLI is needed.
1. Read goals, current source, sitrep/lineage and recent real short reports, including failures, costs, limitations and recurring waste. Name the causal gap and one lesson; if no prior report exists, say so.
2. Define an evidence-based hard goal inside the user's product boundary. Evaluate which responsibilities (implementation, verification, integration, research, documentation, retrospective) have real work; do not invent busywork merely to fill seats.
3. Check write-domain, branch and machine conflicts. Bind actual available tools/people explicitly, with machine/platform and acceptance. Native delegation is optional; on a single-agent host show sequential phases when allowed by project rules. If an actual separate executor is required but absent, disclose the block instead of pretending dispatch happened.
4. Give short executable handoff notes only to relevant real executors: target, machine, write paths, action, exclusions, evidence/acceptance and existing authorization. Chinese projects may use `发给 B` / `短报`; use the user's language. Do not send messages to people/tools unless authorized.
5. Keep planning and implementation responsibilities separate; planning itself does not write business source or publish. Do not privately create branches/worktrees. Record measured cost or unknown; do not invent dollar estimates.

Planning metadata may be updated within scope. A plan/dispatch note is not evidence that work ran. k-go performs one plan then finishes the authorized queue; k-yolo pursues an explicitly authorized overall goal.

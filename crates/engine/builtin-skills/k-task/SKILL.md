---
name: k-task
description: >-
  Plan and dispatch the current task only to its relevant executor roles, with
  machine lines and conflict checks. Use for /k-task, a scoped task assignment,
  or dispatch to specified roles. Whole-project or next-wave role planning is
  /k-plan. Does not write business source; never 发给 O.
license: MIT
metadata:
  origin: kense-labs/kstudio
  adaptation: Kburn portable edition
---

# k-task

Plan and dispatch only the current concrete task or named roles.

Read [the portable contract](references/portable.md) for host capabilities, authorization, logical roles and evidence rules. At a project root, prefer its matching `.kstudio/skills/k-task/SKILL.md` once if present; avoid rereading this same file. Missing project tools are an explicit limitation, not permission to fabricate results. No KStudio App/CLI is needed.
Read sitrep, actual task context and recent failure lessons. Select only responsibilities needed by this task, define exact write paths/machine/branch/acceptance and check conflicts. Do not enumerate unrelated roles, invent hold work or turn a local task into whole-project planning.

Provide brief handoff notes containing action, exclusions, authorization and real evidence requirements. Use native delegation only when present and authorized; otherwise state the sequential execution phases available to this host or the missing executor. Never claim a paste block started a worker. The legacy `print-paste.sh` is optional and must receive only selected roles; it does not bind or launch agents.

Planning does not write business source or publish. An execution request may continue through the allowed executor/phase after planning, respecting project separation rules. Keep one ledger writer and preserve prior evidence. No private branches/worktrees. Overall next-wave planning belongs to k-plan.

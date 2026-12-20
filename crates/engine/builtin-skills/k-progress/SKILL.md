---
name: k-progress
description: >-
  Estimates whole-project completion percentage toward GOALS.md overall goal and
  near-term hard goals, judged against real source/tests (not wave sitrep alone).
  Use when the user runs /k-progress, or asks for overall completion %, 完成度,
  百分比进度, how far the product is, or remaining work to the goal. Overall %
  is not Pass. Does not write business source.
license: MIT
metadata:
  origin: kense-labs/kstudio
  adaptation: Kburn portable edition
---

# k-progress

Estimate whole-project completion against GOALS.md and actual source/tests, not wave status or task counts.

Read [the portable contract](references/portable.md) for host capabilities, authorization, logical roles and evidence rules. At a project root, prefer its matching `.kstudio/skills/k-progress/SKILL.md` once if present; avoid rereading this same file. Missing project tools are an explicit limitation, not permission to fabricate results. No KStudio App/CLI is needed.
Read `.kstudio/workflow/GOALS.md`; run `python3 .kstudio/workflow/progress-scan.py` and `python3 .kstudio/workflow/sitrep.py`. Build a small rubric from the user's overall goal and hard goals, excluding non-goals. Inspect actual implementation and relevant test/runtime evidence for each axis. The scanner is an evidence aid, not an automatic acceptance oracle.

Report the overall estimate or unknown, per-axis evidence and largest remaining gaps; state uncertainty where facts are insufficient. Never derive percent from number of files/tasks, silently count unverified platforms as complete, or equate 100%, L3 or green checks with product Pass. This is read-only; do not expand goals or implement product source.

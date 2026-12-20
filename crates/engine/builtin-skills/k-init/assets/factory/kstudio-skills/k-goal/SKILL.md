---
name: k-goal
description: >-
  Staff-mode (S) overall-goal analysis: clarify goals inside the existing
  product boundary via turtle-soup (海龟汤) yes/no probing one native user form
  per turn, then update .kstudio/workflow/GOALS.md. Use when the user runs
  /k-goal, or asks to set/revise goals, 总体目标, 愿景, or hard goals. Does not
  write business source. Does not invent new product surfaces.
license: MIT
metadata:
  origin: kense-labs/kstudio
  adaptation: Kburn portable edition
---

# k-goal

Clarify or revise the project's overall goal inside the user's existing product boundary.

Read [the portable contract](references/portable.md) for host capabilities, authorization, logical roles and evidence rules. At a project root, prefer its matching `.kstudio/skills/k-goal/SKILL.md` once if present; avoid rereading this same file. Missing project tools are an explicit limitation, not permission to fabricate results. No KStudio App/CLI is needed.
Read current goals and available project facts. Sharpen success criteria rather than inventing an adjacent product/platform. Distinguish real constraints (platform, credentials, explicit scope) from speculation about difficulty.

When an unknown changes the goal, ask one yes/no or A/B question at a time and wait. Use a native form/question tool when available; otherwise use one plain-language chat question. Never dump form JSON or require a missing host plugin. Do not repeat questions already answered. If the user gives enough facts or explicitly asks to write directly, proceed without an interview ritual.

Update `.kstudio/workflow/GOALS.md` with Overall goal, Stretch within product, Near-term hard goals, Non-goals, Real constraints, open questions and Sources. Keep unknowns visible. Preserve unrelated goals/history and use the user's terminology. Do not write product source or enlarge the product boundary. Goal definition is not task acceptance or progress %. Save a concise source-based summary of the change.

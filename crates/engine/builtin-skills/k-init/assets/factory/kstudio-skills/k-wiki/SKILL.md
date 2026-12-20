---
name: k-wiki
description: >-
  Organizes and refreshes project DeepWiki-style knowledge under .kstudio/wiki,
  builds a local static HTML site, and gives the user a file:// URL to open.
  Use when the user runs /k-wiki, or asks for wiki site, DeepWiki, 文档站,
  整理 wiki, or an openable HTML docs address. Does not write business app source.
license: MIT
metadata:
  origin: kense-labs/kstudio
  adaptation: Kburn portable edition
---

# k-wiki

Organize project knowledge and build a standalone offline wiki; no application source changes.

Read [the portable contract](references/portable.md) for host capabilities, authorization, logical roles and evidence rules. At a project root, prefer its matching `.kstudio/skills/k-wiki/SKILL.md` once if present; avoid rereading this same file. Missing project tools are an explicit limitation, not permission to fabricate results. No KStudio App/CLI is needed.
## Authoritative knowledge

Keep narrative under `.kstudio/wiki/`: Home, architecture/diagrams, Tasks, Chronicle, Decisions/ADR and SOP. Read actual project docs/source, goals, decisions and verified evidence before editing. Preserve author content, historical records and existing diagrams. Do not mechanically promote every task/artifact/script to an approved procedure or an execution record.

Ordinary articles use the bundled white three-column documentation chrome, native chapter groups/breadcrumbs/H2-H3 outline, keyboard focus and responsive menus. The bundled graph and task-execution workbenches use their own light full-screen layout; retain top-left return navigation and accessible H1. All assets are local; no sibling Aster/KRun checkout, web service or remote renderer is required.

The Agent authors reusable SOPs in `sop/*.md` for the requested use/operations and engineering/delivery scope, with stable ID, scenario, prerequisites/permissions, ordered steps/checkpoints, stop/recovery, completion checks, sources/revision and verification state. Each SOP has an early authored Kense-paper SVG flowchart with labeled decisions, failure/recovery paths and applicable finite loops, title/desc and a normal original-SVG enlargement link before the image. Retain text steps. Unsupported facts stay pending; document checks do not prove a field drill or release Pass. The builder only indexes existing SOPs using exact managed markers; it preserves procedure bodies and author assets, reports ambiguous markers and shows an honest empty directory.

Tasks.md selects tasks; only actual task-bound timeline.jsonl events (or exact explicit task-ID wave records) become process steps. Preserve IDs/order/status/public request/result/provenance. Source logs are references, not file actions. Ledger rows, inventory/mtime, reports and command strings cannot imply execution. No trace means a task-selectable empty state. Missing duration/model/tokens remain unknown; requests count once despite separate result events. Do not scan host home logs or invent child coverage.

## Build and verify

1. Read project context and choose only necessary knowledge changes; do not overwrite business src or historical ADRs.
2. Support meaningful claims with real project-relative links and verified source line anchors. Keep sources inside the project; do not follow outside symlinks or copy the whole repository.
3. Run `python3 .kstudio/workflow/wiki-site.py`. The bundled assets/helper are portable. Builder refreshes generic diagrams/graph/trace views and SOP index, not business meaning or SOP bodies.
4. Check actual generated links/fragments, source viewers, local HTML/CSS/image dependencies, SVG semantics/geometry and keyboard interactions under file://. Verify desktop/narrow ordinary chrome and affected workbench behaviors in a real browser when available. Report absent browser/platform evidence honestly. A successful build is not visual/semantic acceptance.
5. Record actual changes, checks, limitations and measured cost or unknown in a unique task evidence path; use the assigned single Tasks ledger writer. Provide the absolute file:// URL printed by the builder, optionally an `open` command appropriate to the host. Wiki, diagrams and replay are not Pass or project completion %.

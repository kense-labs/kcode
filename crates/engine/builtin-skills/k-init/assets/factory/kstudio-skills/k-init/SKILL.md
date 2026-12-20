---
name: k-init
description: >-
  Initialize KStudio AI engineering in an existing project or an empty target
  directory from actual project facts. Preview and safely create missing
  .kstudio files without overwriting custom goals, active waves or evidence.
  Use for /k-init or requests to initialize a project's KStudio workflow.
license: MIT
metadata:
  origin: kense-labs/kstudio
  adaptation: Kburn portable edition
---

# k-init

Initialize a real existing or empty project with missing-only AI engineering files. Do not infer that discussing this skill authorizes initialization.

Read [the portable contract](references/portable.md) for host capabilities, authorization, logical roles and evidence rules. At a project root, prefer its matching `.kstudio/skills/k-init/SKILL.md` once if present; avoid rereading this same file. Missing project tools are an explicit limitation, not permission to fabricate results. No KStudio App/CLI is needed.
## Bootstrap

1. Inspect the user's target directory, existing AGENTS.md, README/manifests, CI, goals, waves and dirty files. Preserve custom goals, lineage, evidence and unrelated changes. Do not invent the product goal or real machine/model bindings.
2. Resolve this installed skill directory from the host's skill location. The executable is `scripts/init-kstudio.py` relative to this SKILL.md; it carries its own complete `assets/factory/`. Do not assume the current working directory is the skill folder.
3. Preview first:

```sh
python3 <skill-directory>/scripts/init-kstudio.py --root <project-directory>
```

4. When project initialization is requested/authorized, run the same command with `--apply`. It creates missing files, never overwrites existing files, and reports conflicts. Invalid configuration and symlink boundaries stop instead of replacing authority. The copied factory is finite and portable; the initialized project can initialize another project without this checkout.
5. In the target project run `python3 .kstudio/workflow/sync-k-skills.py` to safely copy complete skills into shared `.agents/skills`, then `python3 .kstudio/workflow/verify-ai-eng.py --level L3`. Use the installer with an explicitly chosen native `--agent` when shared discovery is unsuitable. Installed files do not prove native host discovery/refreshed selection.
6. Replace unknown goals with user-confirmed facts using k-goal when needed. Inspect candidate checks before executing; no discovered script is automatically approved. Add project-specific checks without removing failed checks.

The installer itself does not edit AGENTS/config. Explicit k-init may create a missing AGENTS.md and starter configuration; it retains every existing one. All roles start planned/unbound. No branch, commit, push, runner, cloud or account action is performed. Report created/retained/conflicting files, actual checks and unknowns; initialization/L3 is not product acceptance.

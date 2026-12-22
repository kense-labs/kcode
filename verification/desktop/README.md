# KCode desktop verification

Run `bash verification/desktop/check.sh` from the repository root on macOS with an active GUI session, the desktop build dependencies, Python 3, installed Codex with thread goals, Rust's llvm-tools-preview, Kani and Z3. The checks run serially and stop on failure. Set `BASE` to change the comparison commit from `6fedc39e01211cb5b46f53d4c2bb278e43bb40af`. Keep that commit available locally.

## K compiler MCP gate

The standalone gate uses a compiled engine with a temporary profile. It requires K on the path or `KCODE_KLANG_HOME` set to the compiler directory. Prepare the Cargo cache before the offline build. The Rust build and test gates keep the checked-in Cargo lockfiles.

```sh
cargo build --offline --locked -p kcode --bin kcode-engine
python3 -B verification/desktop/e2e_features.py --klang-engine "${CARGO_TARGET_DIR:-target}/debug/kcode-engine"
python3 -B verification/desktop/klang_capture.py
```

The test creates a K package, checks missing-lock rejection and runs the ten tools over stdio. It executes the built binary, checks seven live LSP actions and nested relative file paths, rejects empty test selections and runs a program that writes over 512 KiB to each pipe. It also checks deadline expiry, verifies the expired PID is gone on POSIX and sends another command to the same server. The GUI and signed-in agent checks are separate.

For projects, set `offlineLocked: true` on `k_check`, `k_claims`, `k_test`, `k_run` or `k_build` to require `--offline --locked`. Standalone files without a manifest retain their previous default. `k_test` always requires at least one test. On compilers without `k claims`, a response with `fallbackFromClaims` reports only compiler diagnostics. An explicit request to enforce `--fail-on-assumed-ffi` fails on those compilers. `k_run` accepts `timeoutSecs` from 5 to 180, default 60.

The formal gate needs Z3, Java and the TLC 1.8.0 release jar in `TLA2TOOLS_JAR` or `~/.cache/model-check-design/tla2tools-1.8.0.jar`. The Rust file digest invalidates the proof on edits. Review the translation and three mutant witnesses before updating the digest. Z3 checks byte retention and JSON eligibility assuming UTF-8 expansion and character boundary bounds. TLC models each stream with zero to five chunks, two pipe slots and a three-chunk prefix. It checks four safety properties and eventual settlement under weakly fair progress. Five separate mutations include waiting for process exit before reading. The model abstracts OS scheduling, process termination and the semantics of the I/O library. The live checks exercise those boundaries on the host.

## Online task verification

Run `bash verification/desktop/online.sh` on a signed-in Mac with K 0.8.3 or later and a file-backed Codex login. This separate check consumes model quota. Each invocation of `live.py --task MODE` starts a desktop app and engine with a temporary profile, links the local Codex login and submits a randomized K program exercise through the composer. The runner reads Codex rollout events and checks the actual workspace with an independent `k run main.k` before and after the task. The menu selects Plan. The other cases use slash commands or an encoded command link. The default offline check never links the login.

The original five cases passed on macOS with the signed engine and bundled UI from 20261220-125208. The inputs are randomized.

- The Ask link returned 201. Plain Ask returned 654. Both rollout records contained read-only instructions, a read-only sandbox and the never approval policy. Both projects stayed unchanged.
- Debug changed the operator, ran the program and changed the result from 317 to 845.
- Goal changed the operator and ran the program. Output changed from 472 to 1208. The completed card reported 4,007 of 25,000 tokens, separate from the 13,749 tokens in the last context snapshot.
- Plan proposed an edit and a test command with current output -90 and expected sum 1216. The recorded collaboration mode was plan and the program stayed unchanged.

Those five checks compared the rendered context card against the final token_count event, including cached input, uncached input, output, total, window and remaining capacity. Both Ask samples separated 10 reasoning tokens from 20 output tokens.

The new `history` case requires the updated checkout or a newer package. Run `python3 -Bu verification/desktop/live.py --task history` with a debug build. It submits two real Ask messages, compares both answers to the K runtime, types an unsent Unicode draft, checks both directions through the full input value, and verifies that only two turns started. Two independent runs passed with program outputs 449 and -242. The earlier 20261220-125208 image predates this feature.

Run `bash verification/desktop/online.sh path/to/KCode.app` to use the signed engine and a temporary copy of the packaged UI with the debug desktop inspector. The signed release GUI itself does not load the injected scratch command.

## Offline and adapter checks

- `bash verification/desktop/linux.sh` uses a local Rust 1.95 Debian container with networking disabled and a populated Cargo registry cache. On Linux ARM64 the component runs passed 146 protocol, 6 notification and 6 adapter tests. They do not exercise a Linux desktop or notification daemon.

- One desktop test stages ten Luau suites and checks that each registered cases. Those suites passed 112 scenarios covering composer history, composer actions, goal status and budget, context details, sidebar, tabs, plugin settings, language, appshots and wallpaper. Other desktop checks exercise K highlighting, minimap navigation, locale catalogs and context updates.
- Engine tests cover in-memory RPC, context arriving after completion and watch/reconnect. These three tests use controlled inputs.
- The adapter run passed 128 unit and 60 integration tests. The integration suite uses a fixture app server. A separate installed Codex process passed the isolated goal test. Five other ignored tests require additional live capabilities or quota and were not run.
- `live.py` starts the macOS app and engine in an isolated profile. It injects a scratch project command and locale into a temporary UI copy. The inspector drives the Chinese composer and checks the registered goal, objective and reported 0 / 25,000 budget. The model endpoint is deliberately offline. The test ends before inference. The offline runner uses ZGX_POPUP_WINDOWS=0 to keep the popover inside the test window. macOS can hold back native popovers while the test is in the background. Set KCODE_VERIFY_NATIVE_POPUPS=1 for a foreground test. It selects modes via search and Enter, clicks the budget input and checks focus before typing. The fixture suite tests pointer selection. Online task runs use the normal native popup configuration.
- `coverage.sh` reports LLVM line counts for six Rust files in the adapters and protocol. It includes instrumented test code in those files. The installed Codex registration test alone reached 42/262 changed lines. All adapter tests combined reached 262/262. The gate applies only to the combined count. LLVM profiles and JSON are in the temporary directory printed at startup. This metric excludes the desktop, Luau, engine and document code and does not measure branches or full end-to-end coverage.

## Formal verification and its limits

Run `bash verification/desktop/prove.sh` for the proof and finite checks. This entry point does not submit model tasks. The results below apply to this working tree. The script exits on an unproved property, an inconsistent SMT premise, an unknown solver result or a failed bounded check.

### Rust properties

Kani 0.68.0 and CBMC 6.11.0 verified **14 harnesses** with **0 failures** (2 unreachable checks). This count includes verifier-generated safety checks and is not a count of product requirements. The verifier warned about unsupported caller location and foreign functions, which were not reached by these proofs.

- `context.py` extracts the production ContextBreakdown type and fits method. For arbitrary u64 counters and total, a u128 reference sum checks that exactly one of two nonempty category families contributes and its sum fits the total. This covers the validation shared by ACP and document storage.
- `source.py` compiles production Rust fragments with `properties.rs` across 13 harnesses:
  - Codex, Claude, Pi usage normalization & overflow rejection; document merge idempotence; turn-scoped permission & read-only Ask isolation; notification priority/deduplication & policy matrix; child queue byte-cap conservation.
  - `k_project_action_refuses_vendor_and_enforces_allowlist` (extracts production `crates/engine/src/klang_mcp.rs` guard): proves `vendor` and unknown actions are unconditionally rejected and only the allowlisted project actions pass.
  - `klang_toolchain_precedence_and_no_shim_recursion` (anchored to `crates/engine/src/klang_toolchain.rs`): proves strict resolution precedence (`env > bundled > data-builtin > k_home > user-klang > path`) and that `cli-shim` entries are never selected recursively.
  - `builtin_skills_merge_preserves_user_and_project_precedence` (anchored to `crates/engine/src/builtin_skills.rs`): proves `project > user > built-in` precedence across all origin combinations.
  - `k_default_stack_directive_present_across_all_modes` (anchored to `crates/mcp/src/jsonrpc.rs`): proves every `KCodeToolsMode` / bridge combination carries the default K stack & no-vendor directive.

The extraction replaces JSON reads and event sinks with typed inputs and collectors. It does not prove deserialization, command dispatch, storage, network ordering, operating-system enforcement or the provider's accuracy. String-to-enum and input adapters require review when the source changes.

### SMT models

`models.py` checks the satisfiability of each premise before checking for violations. Z3 returned `sat` followed by `unsat` for all **42 properties** across 7 models (`ui`, `router`, `invariants`, `async`, `projects`, `build_system`, `orchestration_klang`).

- `ui.smt2` covers budget saturation, minimap range and drag identity, goal isolation and single-chat tab membership. A counterexample at a 0.5 pixel scroll range exposed an incorrect denominator. The drag identity now includes all positive ranges under exact real arithmetic.
- `router.smt2` checks preservation of the active/completed invariant under start, adoption and completion for an arbitrary ID.
- `invariants.smt2` covers a nested comment transition, a context partition step, sampled minimap indices, notification cooldown, field updates on accepted frames and the decimal budget bound.
- `projects.smt2` checks repository equivalence, ordering by creation rank with ID tie-breaking and isolation of removal selections. IDs and creation ranks have a stable total order. The model assumes the group size flag is correct.
- `async.smt2` checks the empty queue, conservation of child event counts including explicit drops, isolation between siblings, stable ownership on rebinding, and rejection of stale watch generations. The model assumes serialized callbacks without generation counter wraparound.
- `build_system.smt2` (`QF_LIA`, 11 properties) models the local build, packaging, signing, recovery, and release state machine:
  1. Architecture mismatch impossible across app, engine, and target (`archVerified`).
  2. Version mismatch impossible across workspace, app, engine, and manifest (`verVerified`).
  3. Unverified artifacts cannot be marked successful (`markedSuccess`).
  4. Checksum/package/manifest/signature failures block release promotion (`canPromoteRelease`).
  5. Partial platform failure across the 6 targets cannot report all-platform success (`allPlatformsOk`).
  6. Unsigned or un-notarized macOS artifacts cannot be marked as official signed releases (`markedOfficialSigned`).
  7. Failed builds or verifications never overwrite the previous verified/published pointer (`publishedAfter`).
  8. Distinct concurrent run IDs map to disjoint run directories (`dirA != dirB`).
  9. Artifact recovery (`collect`) rejects mismatched target, version, or source snapshot digest (`collectAccepted`).
  10. Credentials never enter source snapshots, build logs, or reports under the tracked-only/sanitized/enum-only guards.
  11. Local candidate builds never auto-upload to external release services or embed remote release feed URLs.
- `orchestration_klang.smt2` (`QF_LIA`, 10 properties) models the new command orchestration, built-in skills, and K-first toolchain/MCP invariants:
  1. Orchestration 7-billet resolution completeness: whenever at least one usable harness exists, every billet (`O/B/R/M/S/I/D`) resolves to an available harness (never dangling).
  2. Stale/offline override fallback: unavailable saved overrides always fall back to the working default.
  3. Harness switch clears stale model overrides so incompatible cross-harness model IDs cannot persist.
  4. Custom billet counter stays bounded in `[0, 7]` and equals `0` iff all 7 billets are in Auto mode.
  5. Built-in skills bundle integrity: all 13 embedded skills (12 Kburn + `klang`) are marked ready only when on-disk `.digest` matches `KCODE_BUILTIN_SKILLS_DIGEST`.
  6. Skill precedence & scoping: project > user > built-in; nested `k-init/assets/factory/kstudio-skills/` (`depth > 1`) never shadows top-level skills.
  7. Default K tech stack rule: language-unspecified requests in non-foreign repos select K; explicit user language choice is honored.
  8. K dependency discipline: `k_project` unconditionally rejects `vendor` actions.
  9. K toolchain resolution precedence (`KCODE_KLANG_HOME` > bundled > `$K_HOME/current` > `PATH`) with anti-shim-recursion (`cli-shim` filtered out).
  10. Built-in `klang` MCP attaches across all `KCodeToolsMode` modes, and the desktop UI lint gate rejects any runtime `zgx lint` finding.

These SMT files are handwritten mathematical abstractions. They prove logical consistency of the modeled state transitions over unbounded integers/booleans, NOT mechanical equivalence to the shell/Python/PowerShell/Rust/Luau code. Concrete enforcement is verified separately by `verification/desktop/kact.sh`, `verification/desktop/build_props.py`, Rust unit/integration suites, Luau desktop scenarios, and live end-to-end runs.

### Build system automated regression, property tests & traceability matrix

Run `bash verification/desktop/kact.sh` to execute:
- Syntax checks (`bash -n` on all 8 build scripts, `py_compile` on all 4 Python scripts).
- 14 CLI argument & safety-gate rejection tests through real `kact` (`scripts/build-local.sh`).
- 7 executable property / fault-injection tests in `verification/desktop/build_props.py` (PE machine header parsing, injected ARM64-in-x64 arch mismatch, SHA-256 tampering, partial platform failure, source snapshot secret hygiene over all tracked/nonignored files, tampered snapshot `collect` rejection, no `gh release`/`git push` auto-publish, and macOS `signed` clean-checkout gate).
- All 42 Z3 SMT queries (`verification/desktop/models.py`).

| Requirement | Formal Proof (SMT / Kani) | Property / Fault-Injection / Unit Test | Real End-to-End Verification |
|---|---|---|---|
| Architecture consistency (6 targets) | `build_system.smt2` #1 (Z3) | `build_props.py` PE mismatch, `kact.sh` | `lipo`/`file`/PE `0x8664`/`0xaa64` checks on all 6 real builds |
| Version consistency | `build_system.smt2` #2 (Z3) | `package-zgx-macos.sh`, `qemu-win-stage.sh`, `qemu-windows-guest.ps1` | `--version` verified on macOS/Linux/Windows builds |
| No unverified success / release promotion | `build_system.smt2` #3, #4 (Z3) | `build_props.py` SHA corruption, `kact.sh` | `scripts/build-local.sh verify` + SHA256SUMS cmp |
| Partial failure blocks all-platform pass | `build_system.smt2` #5 (Z3) | `build_props.py` partial platform test | `build-local.sh all` / `build-report.py verify` fail-closed |
| macOS signed/notarized vs ad-hoc distinction | `build_system.smt2` #6 (Z3) | `build_props.py` clean checkout + status enum | Developer ID / Hardened Runtime / ad-hoc status accurately reported in `build.txt` & `build-report.json` |
| Failed build preserves previous good run | `build_system.smt2` #7 (Z3) | `macos-release.sh` atomic `signed` symlink, unique `mktemp -d` dirs | Verified across multiple candidate/QEMU runs |
| Concurrent build directory isolation | `build_system.smt2` #8 (Z3) | Unique `mktemp -d` + `ZGX_PACKAGE_TAG` per run | Parallel `win-x64` + `win32-arm64` + `krun-amd64` runs |
| Recovery (`collect`) snapshot binding | `build_system.smt2` #9 (Z3) | `kact.sh` invalid run names, `build_props.py` tampered snapshot | Real `win32-x64` `collect` recovery verified |
| Zero credential leakage | `build_system.smt2` #10 (Z3) | `build_props.py` 3,650-file snapshot hygiene scan | `doctor` / `status` / `build.txt` enum-only fields |
| No auto-upload on local candidate | `build_system.smt2` #11 (Z3) | `kact.sh` rejects `publish`, `build_props.py` static guard | `kcode-update.json` empty feed + zero remote publish |
| 7-billet Orchestration workflow & fallback | `orchestration_klang.smt2` #1–#4 (Z3) + `bounded.luau` exhaustive 16×3×7 proof | `apps/zgx/ui/tests/orchestration.test.luau` (desktop scenarios) | `e2e_features.py --app` (packaged v0.3.33): live bind `B -> Codex`, EN↔ZH switch, restart persistence, Reset node/all |
| 13 Built-in Skills (12 Kburn + `klang`) | `orchestration_klang.smt2` #5–#6 (Z3) + Kani #13 + `bounded.luau` 13×3×2 EN/ZH proof | `kcode-engine` `builtin_skills` + `completion::tests` + bilingual composer scenario | `e2e_features.py --app`: 13 built-ins, `.codex/skills/k-task` project override wins, 1-click `$k-init`, real Codex `$k-init`/`$k-status`/`$k-review` |
| K-first default stack + K toolchain/LSP/MCP | `orchestration_klang.smt2` #7–#10 (Z3) + Kani #11, #12, #14 | `kcode-mcp` (126 tests), `kcode-engine` `klang` (4 tests) | `e2e_features.py --app`: all 10 `klang-mcp` tools + 5 `k_lsp 3.17` actions + `vendor` refusal + `cli-shim/k` anti-recursion + real Codex K-first (`prime.k`) & explicit Python (`fact.py`) |
| Zero `zgx lint` runtime UI findings | `orchestration_klang.smt2` #10 (Z3) | `ZGX_DESIGN_LINT=error` `desktop_feature_scenarios` (119 scenarios) | `e2e_features.py --app`: 0 `zgx lint` lines across 2 full live runs + Settings/composer |
| Installed package real task E2E | `ui.smt2`, `router.smt2`, `invariants.smt2`, Kani 14 harnesses | `desktop_proof.rs` (89,322 assertions), Luau 119 scenarios | `e2e_package.py` v0.3.33 ARM64 (`ask`/`ask-chip`/`debug`/`plan`/`goal`/`history`) + x86_64 Rosetta (`ask`); Linux ARM64 & x64; Windows 11 x64 & ARM64 Inno Setup + IPC + uninstall |

### Bounded desktop checks

The desktop test in `apps/zgx/src/desktop_proof.rs` runs extracted Luau sections and real production modules in the app VM with synchronous state cells. The current run made **89,322 assertions** in 0.62s. This is finite exploration, with the following bounds (in addition to the original tabs, projects, activity shelf, wallpaper, plugins, context, composer, minimap, K syntax, and history proofs):

- **7-billet Orchestration (`orchestration_model.luau`)**: All 16 subsets of 4 harnesses × 3 readiness configurations (neutral, signed-in dominance, disabled skip) × all 7 billets (`O/B/R/M/S/I/D`) × auto, offline override fallback, missing-model fallback, valid custom override, `set_model`, `set_harness` stale-model reset, `reset_node`, `reset_all`, and 12-skill 3-phase partitioning.
- **13 Built-in Skills Bilingual Localization (`invocations.luau`)**: All 13 built-in skills × 3 built-in path formats (POSIX, Windows, empty) × both `en` and `zh-Hans` locales (verifying non-empty distinct EN/ZH strings and zero raw path/frontmatter leakage), plus verbatim preservation of custom project overrides.

- Four single-chat IDs in canonical order, at most one preview, one two-chat split, every target and both click gestures. A separate lockstep check compares all 7,776 sequences of five single or double clicks on three chats against a set of kept IDs and an optional preview. Each prefix checks membership and unique keys. Three projects, three repository classes and every selection mask. Ten status classes, all shelf flags and all four-group presence masks.
- Wallpaper source precedence across 12 configurations. Plugin label projection for built-in and unknown IDs, including preservation of option values. Desktop locale checks compare 3,354 keys in each of the English and Simplified Chinese catalogs and check ICU arguments. They do not establish translation quality.
- Context totals 0 through 8 with paired counts from -1 through 9. Composer prefix transitions, empty tasks, attachments and repeated decimal digits of lengths 1 through 17. Multi-agent coverage stops at command validation and draft transitions.
- Composer history runs the production navigation module with a simulated editor and a fixed transcript. All 256 length-eight Up/Down traces check text and byte caret against a reference index. The transcript includes duplicate prompts, a multiline prompt, another agent, an assistant reply, pending and failed sends, and blank text.
- Minimap rows 1 through 64, sampled heights and offsets, a subpixel regression, K token classes and nested comments through depth 16. Layout, painting, timing and arbitrary source programs are outside those bounds.

Two additional Rust checks exercise the implementation directly.

- `desktop_bounded_snapshot_sequences` executes all 1,024 length-two sequences of 32 frame variants through the desktop view. Each field is missing, cleared, malformed or populated and each frame has a valid or invalid count. Assertions check the published state and whether the subscription generation changed.
- `desktop_bounded_child_routes` runs all 46,656 length-six sequences over two child message operations and four binding operations. A separate queue per child predicts buffered order, owner identity, emitted content and byte accounting after every operation. These are local events. No remote child is started.

## macOS release and notification checks

Run `bash verification/desktop/package-macos.sh path/to/KCode.dmg` to check a signed package. The script compares the SHA-256 sidecar if present, verifies the image, signature and stapled ticket, mounts it read-only and checks the application identity, signature and Gatekeeper assessment. Set `STAGED_APP` to the signed app used for task tests and append `--checkout apps/zgx` to compare both executables, the resource manifest and all packaged UI and plugin files. The 0.3.32 arm64 image from 20261220-125208 passed all checks, including 1,578 resource files across the UI and three plugins. SHA-256 is `d47d0c17f048f86b0d77fb825dcd661383920635e051fc63b1ec01ef57580aeb`.

Run `python3 -Bu verification/desktop/live.py --notification-app path/to/KCode.app` with the signed KCode bundle and a built debug desktop. This opt-in check uses an online model task and a temporary profile with foreground notifications enabled. It verifies the signed engine result against the K runtime and correlates the unique KCode notification during the completion window with the macOS delivery decision. It fails if the logs are missing or ambiguous or if presentation is suppressed. Log wording may vary by OS version. A positive presentation decision cannot establish that a person saw the banner.

Three signed-engine runs including the latest build returned VERIFIED 244. On this Mac, usernoted recorded delivery but reported authorization Denied and shouldPresent false each time. The banner check remains failed. The test did not change system permissions.

## Outstanding live checks

Other model providers, real multi-agent execution, visible macOS banners, Linux and Windows desktop execution remain unverified. No full-product coverage percentage is available.

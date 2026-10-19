---
task_id: 004
task_name: steering-style-project-rules
type: refactor
status: draft            # draft → ready → active → done | blocked | dropped
branch: ~                # `scripts/sdd start` fills in: sdd/NNN-short-slug
alignment: pending       # `scripts/sdd align` → pending, `align-resolve` → resolved
verify: pending          # `scripts/sdd verify` → passed | failed (gate for start/implement)
critique: pending        # `scripts/sdd critique` → converged | needs_user | max_rounds | skipped
critique_score: ~        # last reviewer score, 0-10
critique_rounds: 0       # rounds spent in the critique-to-action loop
created: 2026-10-19
updated: 2026-10-19
target_version: 0.5.0
blocked_reason: ~
dropped_reason: ~
---

# [REF-004] Steering-style project rules: `.claude/rules/`, skills and `sdd sync-rules`

> Don't repeat CLAUDE.md; reference it only. Write any deviations in §9.

> A test safety net is required for refactors; if coverage is insufficient, open a test spec first.
> This refactor touches shell tooling, agent definitions, templates and documentation only — no
> Kotlin. The test approach is in §3.10.

## 1. Motivation

SddApp keeps every project rule in one file, `CLAUDE.md`, and loads all of it into every agent run.
Kiro's "steering" model splits the same knowledge into small files with an explicit load condition
(always, on matching files, on request, on description match). Claude Code and the Copilot CLI
support the same model natively; SddApp does not use it. Four problems follow:

1. **Stack rules are duplicated outside `CLAUDE.md`.** Agent definitions name Android libraries
   directly, so editing `CLAUDE.md` is not enough to change what the agents enforce:
   - `.claude/agents/sdd-critique.md:56` (R1: "RxJava2-only, Hilt, Timber, Gson"),
     `:57` (R2: "Request/Response/ViewEntity"), `:131` (`LoginResponse` / `LoginViewEntity` example);
   - `.claude/agents/sdd-verify.md:35` ("hardcoded user-facing strings" is an always-FAIL rule);
   - `.claude/agents/sdd-implement.md:37-38` ("ViewEntity names, Hilt scopes");
   - `.claude/agents/sdd-align.md:32` ("ViewEntity/state cases … flavour/environment");
   - `scripts/sdd` `verify_prompt` says "Judge the spec's CONTENT against CLAUDE.md only".
   Meanwhile `kit/sdd-usage.md:169` states the agent definitions "are stack-independent".
2. **Copilot sees no path-specific rules.** Copilot reads `CLAUDE.md`, but its path-scoped
   mechanism is `.github/instructions/*.instructions.md` with `applyTo`, and nothing in SddApp
   produces those files.
3. **Code agents carry rules that do not apply to the files they touch.** The guide warns that
   "the longer `CLAUDE.md` gets the less reliably agents follow it" (`kit/sdd-usage.md`, §6). A
   rule that only governs some files (UI resources, one module) has no way to stay out of the
   context of an agent that never touches those files.
4. **Long procedures have no home.** A release checklist or migration guide either bloats
   `CLAUDE.md` (loaded every run) or lives outside the agents' reach.

The gain from item 3 is limited by how SddApp works: every lifecycle agent, including
`sdd-implement`, reads `spec.md`, and the spec-phase agents must see every rule to judge a spec.
Conditional loading therefore helps only code agents (`sdd-implement`, `kotlin-ktlint`) and only for
rules that govern a subset of the code. Items 1, 2 and 4 hold regardless.

Evidence gathered on 2026-10-19 with Claude Code 2.1.302, using marker files in a probe repository
(`CLAUDE.md`, `@import`, `.claude/rules/` with and without `paths`, a nested `CLAUDE.md`, a skill),
dispatched exactly as `driver-claude.sh` does (`claude -p "Use the X subagent …"`, `readonly` flags):

| Mechanism | Main session | Subagent (sonnet) | Subagent (haiku) |
| --- | --- | --- | --- |
| `CLAUDE.md`, `@import`, `.claude/rules/*.md` without `paths` | Loaded at launch | Loaded at launch | Loaded at launch |
| `.claude/rules/*.md` with `paths`, matching file read | Appended to that Read result | Appended, accepted as a rule | Appended, **ignored** ("arrived inside a tool result") |
| Nested `app/di/CLAUDE.md`, file in that folder read | Appended to that Read result | Appended, accepted | Appended, **ignored** |
| Skill, request matches `description` | Loaded through the Skill tool | Not tested | Not tested |
| Skill, prompt starts with `/name` | Loaded | Not tested | Not tested |
| Untrusted workspace (trust dialog never accepted) | Rules still load | Rules still load | Rules still load |

The haiku result is a single run and may vary; it is the reason for the placement rule in §3.3.

## 2. Current State

**Where rules live today**

| File | Content | Loaded by |
| --- | --- | --- |
| `CLAUDE.md` (installed from `kit/claude-template.md`) | Three empty project sections + the spec-driven rule | Claude: every run, whole. Copilot: every run, whole |
| `.claude/agents/sdd-*.md` | Role instructions **plus** the Android rules listed in §1.1 | Claude: as the subagent's system prompt. Copilot: via `.github/agents/*.agent.md` from `sdd sync-agents` |
| `.github/copilot-instructions.md` | `@CLAUDE.md` + the spec-first rule | Copilot: every run |
| `scripts/sdd` `verify_prompt` | Scope paragraph naming `CLAUDE.md` only | Both backends, in the verify prompt |

**How a run is started** (unchanged by this spec)

- Claude: `claude -p "Use the <agent> subagent …" --model <role model> --settings sddapp/claude-settings.json --permission-mode {acceptEdits|bypassPermissions|dontAsk}`, stdin from `/dev/null`, cwd = project root (`scripts/lib/driver-claude.sh`).
- Copilot: `copilot -p <prompt> --agent <agent> --model <role model> --allow-tool <per mode> --no-ask-user --plugin-dir sddapp/copilot-plugin` plus `--deny-tool` entries (`scripts/lib/driver-copilot.sh`).
- Every command starts a new process, so rules are always read fresh from disk. There is no
  session state to go stale between commands.

**Kit distribution**

- `kit/manifest.txt` lists what `install.sh` copies. It contains no `.claude/rules/`,
  `.claude/skills/` or `.github/instructions/` entries.
- `scripts/sdd-release` builds the payload from `kit/manifest.txt` paths only; a file not in the
  manifest is never shipped.
- `install.sh --update` keeps the user-owned `CLAUDE.md .claude/settings.json .claude/agents/`
  (`install.sh:275`), regenerates `.github/agents/` with `sdd sync-agents` (`install.sh:301-302`),
  and on failure only warns (`install.sh:320-324`).
- `sdd sync-agents` (`cmd_sync_agents`, `sync_one_agent`) is the only generator of Copilot files.
  It writes a `<!-- GENERATED … -->` marker into each output. `driver_copilot_warn_drift` detects
  stale generated agents by re-running `sync_one_agent` into a scratch directory and diffing.

**This repository's own `CLAUDE.md`** holds the Android rules for the sample app. It is not the
kit's `CLAUDE.md`; `RELEASING.md` ("What a release is") documents that the kit ships
`kit/claude-template.md` instead.

## 3. Target State

### 3.1 File layout

```
CLAUDE.md                          always · spec-driven rules, pointer to .claude/rules/
.claude/
├── rules/                         Claude: always (no paths) or conditional (paths)
│   ├── <topic>.md                 no frontmatter         → loaded at launch, every run
│   └── <topic>.md                 paths: [globs]         → loaded when a matching file is read,
│                                                           written or edited
├── skills/<name>/SKILL.md         Claude and Copilot: description match, or /name
└── agents/sdd-*.md                role instructions only, no stack rules
.github/
├── copilot-instructions.md        unchanged apart from one pointer line (§3.8)
├── agents/*.agent.md              generated by sdd sync-agents (unchanged)
└── instructions/*.instructions.md GENERATED by the new sdd sync-rules from .claude/rules/
```

`.claude/rules/` and `.claude/skills/` belong to the project, like `CLAUDE.md`. The kit does not
ship any files in them (§3.9).

### 3.2 Which agent sees which rules

Two different needs, two mechanisms:

- **Spec-phase agents judge the spec against every rule.** `sdd-align`, `sdd-critique`,
  `sdd-refine` and `sdd-verify` read every file under `.claude/rules/` with their Read tool at the
  start of their run, in addition to what loads automatically. Their agent definitions and
  `verify_prompt` say so (§3.6). Conditional rules therefore never need a `specs/**` pattern.
- **Code agents receive only the rules for the files they touch.** `sdd-implement` and
  `kotlin-ktlint` do not read `.claude/rules/` explicitly. They get the always rules at launch and
  each conditional rule when they read, write or edit a matching file.

| Agent | Model · mode | Reads explicitly | Rules it receives |
| --- | --- | --- | --- |
| `sdd-align` | opus · edit | `spec.md`, every `.claude/rules/**/*.md` | All rules |
| `sdd-critique` | opus · readonly | `spec.md`, `sdd-verify.md`, every rule file, sometimes source | All rules |
| `sdd-refine` | sonnet · edit | `spec.md`, `critique/round-N.md`, every rule file | All rules |
| `sdd-verify` | sonnet · readonly | `spec.md`, every rule file | All rules |
| `sdd-implement` | sonnet · full | `spec.md`, the task's source files | Always rules + conditional rules matching files it reads, writes or edits |
| `kotlin-ktlint` | haiku · edit | The `.kt` files with violations | Always rules (reliably); conditional rules may be ignored (§1) |

Rule files read with the Read tool arrive as tool results, the same channel in which haiku ignored
appended rules. The spec-phase agents run on opus and sonnet, where the probe showed rules in
tool results being followed.

### 3.3 Rule file format and placement

A rule file is Markdown with an optional YAML frontmatter block that must start on line 1.

```markdown
---
paths:
  - "**/presentation/**"
  - "**/res/values/**"
---
# User-facing strings
…
```

**Placement rules** (also stated in the guide, §3.8):

1. A rule that `CLAUDE.md` or the rule itself marks non-negotiable or FORBIDDEN is **never**
   conditional. It has no `paths`.
2. A rule that applies to any class carrying an annotation or base type found across layers
   (for example DI scopes on `@Inject constructor` classes) is never conditional.
3. A rule that `kotlin-ktlint` must follow is never conditional (haiku, §1).
4. Only a rule that governs a clearly bounded set of files gets `paths`.

**Supported forms of `paths`** in `sdd sync-rules` (each item a double-quoted, single-quoted or
unquoted glob):

| Form | Example |
| --- | --- |
| Block list | `paths:` followed by `  - "**/presentation/**"` lines |
| Flow list | `paths: ["**/presentation/**", "**/res/values/**"]` |
| Single string | `paths: "**/presentation/**"` |
| Comma-separated string | `paths: "**/presentation/**, **/res/values/**"` (split on commas outside braces, items trimmed) |

**Classification**, applied in this order:

1. **No frontmatter:** line 1 is not exactly `---`. A `---` block further down is body text.
   → always rule, no warning.
2. **Unparseable frontmatter:** line 1 is `---` and any of these holds: no closing `---` line;
   `paths:` with an empty value and no list items below it; a flow list with unbalanced `[` `]`
   or quotes; a list item or string that is empty after trimming.
   → `sync-rules` prints a warning naming the file and the reason and generates the file as an
   always instruction (`applyTo: "**"`). This case alone leaves the exit status at 0.
   Rationale: Claude Code documents that frontmatter which does not parse is ignored and the rule
   loads as if it had no `paths`; its behaviour for these specific cases is not documented, so
   `sync-rules` errs toward always, the superset.
3. **Frontmatter without `paths`:** → always rule.
4. **`paths` present and parsed:** → conditional rule, subject to the brace check below.

Further rules:

- Any frontmatter key other than `paths` is ignored by Claude Code; `sync-rules` ignores it too.
- A glob containing `{` with a `,` inside it (brace alternation) is valid for Claude Code but
  cannot be expressed in Copilot's comma-separated `applyTo`. `sync-rules` fails that file with
  its name and the pattern and generates nothing for it.
- Every `.md` file under `.claude/rules/` is loaded by Claude Code, recursively. A `README.md`
  placed there becomes a rule.

### 3.4 `sdd sync-rules`

New command, implemented in a new sourced file `scripts/lib/rules.sh`, modelled on
`cmd_sync_agents`:

```
sdd sync-rules
  ├─ 0. no .claude/rules/ directory      → print "nothing to sync", exit 0
  ├─ 1. for each .claude/rules/**/*.md (sorted, recursive)
  │      classify per §3.3
  │      brace-with-comma pattern         → error naming file + pattern, mark run failed, skip file
  │      unparseable frontmatter          → warn with file + reason; generate as applyTo "**"
  │      always rule                      → applyTo: "**"
  │      conditional rule                 → applyTo: "<p1>,<p2>,…"   (order preserved)
  │      write .github/instructions/<relative path, "/" replaced by "-">.instructions.md
  │        lines 1-3: frontmatter with applyTo
  │        line 4:    <!-- GENERATED by ./scripts/sdd sync-rules from .claude/rules/<rel> — do not edit -->
  │        then:      the rule body without its frontmatter
  ├─ 2. delete .github/instructions/*.instructions.md files that carry the GENERATED marker
  │      and whose source rule no longer exists
  ├─ 3. never touch an .instructions.md file without the GENERATED marker (hand-written)
  └─ 4. exit 1 if any file failed in step 1, else 0
```

Requirements:

- **Idempotent.** A second run with unchanged sources produces no `git diff`.
- **Portable.** bash 3.2, BSD and GNU userlands, no `yq`; same constraints as `scripts/sdd`.
- **Name collisions.** `.claude/rules/a/b.md` and `.claude/rules/a-b.md` both map to
  `a-b.instructions.md`. `sync-rules` detects this, fails with both source names, and writes
  neither.
- **Drift warning.** Extend `driver_copilot_warn_drift` the same way it works for agents: run the
  `rules.sh` generator into a scratch directory, diff against `.github/instructions/`, warn with
  the list of stale files, and run anyway.

### 3.5 Skills

- Project skills live in `.claude/skills/<name>/SKILL.md`. Claude Code reads them there, and the
  Copilot CLI documentation lists `.claude/skills` as a project skill directory, so no sync step
  is needed.
- A skill meant to load only on request uses `disable-model-invocation: true` and is invoked as
  `/<name>`. This field is documented for Claude Code only; under Copilot such a skill may also
  load by description match. The guide states this limitation.
- In `claude -p`, only the first skill on a prompt line is loaded. SddApp agents must not rely on
  stacking skills.

### 3.6 Stack-neutral agent definitions

Each agent definition keeps its role, process and output contract, and refers to "the project
rules" (CLAUDE.md and `.claude/rules/`) instead of naming libraries:

| File | Current text | Target text (meaning) |
| --- | --- | --- |
| `sdd-critique.md:56` R1 | "Architecture, DI scopes, RxJava2-only, Hilt, Timber, Gson — every constraint …" | "Every rule in CLAUDE.md and `.claude/rules/` that the spec touches is honoured; any deviation is declared under Deviations with a reason." |
| `sdd-critique.md:57` R2 | "Request/Response/ViewEntity are named and typed …" | "The contracts the project rules require are named and typed; error, empty and loading states are specified; nullability is explicit." |
| `sdd-critique.md:131` | `LoginResponse` / `LoginViewEntity.Error` example | A stack-neutral example, e.g. "add an `error` field of the error type the project rules name, and an error state to the UI model" |
| `sdd-verify.md:35` | "hardcoded user-facing strings" in the always-FAIL list | Removed; becomes `.claude/rules/ui-strings.md` in this repository (§3.7) |
| `sdd-implement.md:37-38` | "request/response base classes, ViewEntity names, Hilt scopes" | "the contracts, names and lifetimes the spec and the project rules define" |
| `sdd-align.md:32` | "missing ViewEntity/state cases … flavour/environment assumptions" | "missing contract or state cases, error paths, scope edges, environment assumptions" |
| `sdd-align.md:29`, `sdd-critique.md:143`, `sdd-refine.md:27`, `sdd-verify.md:25` | "CLAUDE.md is already loaded … reference its rules by section number" | "CLAUDE.md is already loaded. Before judging the spec, read every file under `.claude/rules/` with Read. Cite a rule as `<file>` › `<heading>`; rule files have no section numbers." |
| `sdd-implement.md:26`, `kotlin-ktlint.md:30` | "CLAUDE.md is already loaded …" | "CLAUDE.md and the always rules under `.claude/rules/` are already loaded. Rules for a specific file are appended when you read, write or edit it; they are project rules, follow them." |
| `scripts/sdd` `verify_prompt` | "Judge the spec's CONTENT against CLAUDE.md only." | "Judge the spec's CONTENT against CLAUDE.md and every rule file under `.claude/rules/` only." |

### 3.7 This repository's own rules (dogfood)

This repository is both the kit and an Android sample app. Its own `CLAUDE.md` is split as an
example of the target layout. None of these files are added to `kit/manifest.txt`, so no project
receives Android rules from the kit.

Destination of every item in the current `CLAUDE.md`:

| Current `CLAUDE.md` item | Destination | `paths` |
| --- | --- | --- |
| Architecture & Data Flow: dependency direction | `.claude/rules/architecture.md` | none (always) |
| Architecture & Data Flow: "Each layer's job in one sentence" | `.claude/rules/architecture.md` | none (always) |
| Technology (non-negotiable): all five bullets | `.claude/rules/tech.md` | none (always; non-negotiable, placement rule 1) |
| Dependency Injection: "Binds dependencies with the correct lifetime" | `.claude/rules/di.md` | none (always; placement rules 1 and 2) |
| Dependency Injection: `@ActivityRetainedScoped` bullet | `.claude/rules/di.md` | none (always) |
| Dependency Injection: `@Binds` / no manual `@Provides` bullet | `.claude/rules/di.md` | none (always) |
| Dependency Injection: "Exception (stays Singleton, wider scope)" bullet | `.claude/rules/di.md` | none (always) |
| Dependency Injection: the five DON'T rules | `.claude/rules/di.md` | none (always; non-negotiable) |
| Spec-Driven Development: all three bullets, including the "Agent rule (non-negotiable)" | Stays in `CLAUDE.md` | n/a |
| (from `sdd-verify.md:35`) no hardcoded user-facing strings | `.claude/rules/ui-strings.md` | `**/presentation/**`, `**/res/values/**` |

`CLAUDE.md` keeps its "Spec-Driven Development" section and gains one line: "Project rules live in
`.claude/rules/`." In this repository only `ui-strings.md` is conditional; every other rule is
non-negotiable or cross-layer and stays always, per §3.3.

### 3.8 Documentation updates

| File | Section | Change |
| --- | --- | --- |
| `kit/sdd-usage.md` | §6 "Adapt CLAUDE.md to your project" | Rewrite as "Adapt the project rules": what stays in `CLAUDE.md`, what moves to `.claude/rules/`, the four load conditions as a table (always, `paths`, nested `CLAUDE.md`, skill), the four placement rules of §3.3, and that spec-phase agents read every rule file. Replace "The agent definitions under `.claude/agents/` are stack-independent and usually need no change" with a sentence that is true after T6–T9 |
| `kit/sdd-usage.md` | "Folder structure" | Add `.claude/rules/`, `.claude/skills/`, `.github/instructions/` (marked GENERATED), `scripts/lib/rules.sh` |
| `kit/sdd-usage.md` | "Other commands" | New `### sync-rules` after `### sync-agents`: inputs, outputs, GENERATED marker, idempotency, the supported `paths` forms, the brace-with-comma error, the unparseable warning, the name-collision error |
| `kit/sdd-usage.md` | "Agents" | The §3.2 table |
| `kit/sdd-usage.md` | "Updating the kit" | `--update` never touches `.claude/rules/` or `.claude/skills/` (not in the manifest) and regenerates `.github/instructions/` |
| `kit/sdd-usage.md` | "Troubleshooting" | Rows: rule not applied (pattern does not match the files the code agent reads); rule applied everywhere (unparseable frontmatter; check with `claude --debug`); Copilot ignores a rule (run `sdd sync-rules`); a `README.md` in `.claude/rules/` became a rule |
| `kit/sdd-usage.md` | "Changes in this version" | 0.5.0 entry summarising §5 |
| `kit/sdd-usage.md` | "Limitations" | `disable-model-invocation` is Claude-only (§3.5); conditional rules arrive inside tool results and a smaller model may ignore them; `applyTo` cannot express brace alternation |
| `kit/claude-template.md` | Header comment | Point to `.claude/rules/` for stack rules; keep the three sections as optional headings |
| `README.md` | "Each project gets its own copy (…)" paragraph | Add that project rules and skills are the project's own files, not part of the kit |
| `.github/copilot-instructions.md` | Body | One line: "Path-specific rules are in `.github/instructions/`, generated by `./scripts/sdd sync-rules`." |
| `RELEASING.md` | "What a release is" | Next to the sentence that this repository's `CLAUDE.md` is not shipped, add that its `.claude/rules/` is not shipped either, because `scripts/sdd-release` copies only `kit/manifest.txt` paths |

### 3.9 Installer

- `kit/manifest.txt` gains `scripts/lib/rules.sh`.
- `install.sh` runs `sdd sync-rules` right after its existing `sync-agents` call, and reports a
  failure with a warning in the same block that reports a `sync-agents` failure. A sync failure
  does not fail the install.
- The user-owned list (`install.sh:275`) does not change: the kit never ships files under
  `.claude/rules/` or `.claude/skills/`, so the installer never writes there.

### 3.10 Test approach and closing

- **Deterministic part:** `scripts/test/rules-test.sh` (T5) builds fixtures in a temporary git
  repository and asserts the `sync-rules` behaviour listed in §7. It lives in the kit repository
  only and is not added to `kit/manifest.txt`.
- **Agent behaviour:** a live check (T14) with real agents on the Claude backend, recorded as a
  Changelog row with the model names and the outcome.
- **Regression of existing commands:** a fixture spec created with v0.4.0 is run through `list`,
  `ready`, `align-resolve`, `start` and `sync-agents` before and after the change; the outputs
  and the resulting front matter match (T5).
- **Closing:** `sdd done` runs `./gradlew checkCodeQuality assembleDevDebug`, which this
  repository does not define. As `kit/sdd-usage.md` ("10. Finish") allows, this spec is closed by
  setting `status: done` by hand once every §7 criterion passes.

## 4. Affected Files

- [ ] `scripts/lib/rules.sh` — **new**: frontmatter parser, `cmd_sync_rules`, generator used by the drift check
- [ ] `scripts/sdd` — source `rules.sh`; `sync-rules` in `usage` and `main`; `verify_prompt` wording
- [ ] `scripts/lib/driver-copilot.sh` — `driver_copilot_warn_drift` also checks instructions
- [ ] `.claude/agents/sdd-critique.md` — R1, R2, example at :131, sentence at :143
- [ ] `.claude/agents/sdd-verify.md` — remove the strings rule at :35, sentence at :25
- [ ] `.claude/agents/sdd-implement.md` — :37-38, sentence at :26
- [ ] `.claude/agents/sdd-align.md` — :32, sentence at :29
- [ ] `.claude/agents/sdd-refine.md` — sentence at :27
- [ ] `.claude/agents/kotlin-ktlint.md` — sentence at :30
- [ ] `.github/agents/*.agent.md` — regenerated by `sdd sync-agents`, never hand-edited
- [ ] `CLAUDE.md` (this repository) — split per §3.7
- [ ] `.claude/rules/architecture.md`, `tech.md`, `di.md`, `ui-strings.md` — **new**, this repository only
- [ ] `.github/instructions/*.instructions.md` — **new**, generated by `sdd sync-rules`, never hand-edited
- [ ] `kit/manifest.txt` — add `scripts/lib/rules.sh`
- [ ] `install.sh` — run `sync-rules` after `sync-agents`
- [ ] `kit/sdd-usage.md`, `kit/claude-template.md`, `README.md`, `.github/copilot-instructions.md`, `RELEASING.md` — §3.8
- [ ] `scripts/test/rules-test.sh` — **new**, kit repository only, not in the manifest

## 5. Breaking Changes

- [ ] None
- [x] Yes:
  1. **Agents stop enforcing Android rules on their own.** A project that relied on the
     hard-coded Hilt/RxJava/Timber/Gson/ViewEntity checks in the agents, without stating those
     rules in `CLAUDE.md` or `.claude/rules/`, loses them. The 0.5.0 changelog entry says this and
     points to §6 of the guide.
  2. **`sdd-verify` no longer fails specs for hardcoded user-facing strings** unless the project
     declares that rule.
  3. **Copilot users must run `sdd sync-rules`** after adding or changing a rule. Without it,
     Copilot code runs see only `CLAUDE.md` and the always rules they read explicitly. The drift
     warning makes this visible.
  4. **Projects with an existing `.github/instructions/`** keep their hand-written files untouched;
     only files carrying the GENERATED marker are written or deleted.
  5. **Spec-phase agent runs read more files.** Reading every rule file adds tool calls and
     context to align, critique, refine and verify runs, in exchange for judging against all rules.

## 6. Task List

- [ ] T1 – Create `scripts/lib/rules.sh` with the frontmatter parser for §3.3: the four `paths`
      forms and the four-step classification, returning the pattern list, an always result, or
      an unparseable result with its reason; reject brace-with-comma patterns with file and
      pattern in the error.
- [ ] T2 – Implement `cmd_sync_rules` in `rules.sh` per §3.4 steps 0–4: path mapping, GENERATED
      marker, stale-file deletion limited to marked files, name-collision detection, exit status.
- [ ] T3 – Wire `sync-rules` into `scripts/sdd` (`source`, `usage`, `main`).
- [ ] T4 – Extend `driver_copilot_warn_drift` to regenerate instructions into a scratch directory
      with the `rules.sh` generator and warn on any byte difference, as it does for agents.
- [ ] T5 – Write `scripts/test/rules-test.sh` covering every `sync-rules` criterion in §7 and the
      regression check of §3.10.
- [ ] T6 – Rewrite R1, R2 and the example at `:131` in `.claude/agents/sdd-critique.md` per §3.6.
- [ ] T7 – Remove the strings rule from `.claude/agents/sdd-verify.md:35`; update `verify_prompt`
      in `scripts/sdd` per §3.6.
- [ ] T8 – Update `.claude/agents/sdd-implement.md:37-38` and `.claude/agents/sdd-align.md:32`
      per §3.6.
- [ ] T9 – Replace the "already loaded" sentences in all six agent definitions per §3.6 (the four
      spec-phase agents gain the read-every-rule-file instruction). Run `./scripts/sdd sync-agents`.
- [ ] T10 – Split this repository's `CLAUDE.md` per the §3.7 table; run `./scripts/sdd sync-rules`
      and commit the generated files.
- [ ] T11 – Add `scripts/lib/rules.sh` to `kit/manifest.txt`; make `install.sh` run `sync-rules`
      per §3.9.
- [ ] T12 – Update `kit/sdd-usage.md` per every `kit/sdd-usage.md` row of §3.8.
- [ ] T13 – Update `kit/claude-template.md`, `README.md`, `.github/copilot-instructions.md` and
      `RELEASING.md` per §3.8.
- [ ] T14 – Live check on the Claude backend per the last three criteria of §7; record the result
      as a Changelog row.

## 7. Acceptance Criteria

- [ ] Existing tests pass (behaviour preserved): the §3.10 regression check shows identical output
      and front matter for `list`, `ready`, `align-resolve`, `start` and `sync-agents` (T3, T5, T9)
- [ ] New structure conforms to CLAUDE.md: every item in the §3.7 table is present in its
      destination file, and `CLAUDE.md` still contains all three Spec-Driven Development bullets (T10)
- [ ] `.claude/rules/architecture.md`, `tech.md` and `di.md` have no `paths`;
      `.claude/rules/ui-strings.md` has exactly `**/presentation/**` and `**/res/values/**` (T10)
- [ ] `grep -nE 'Hilt|RxJava|Timber|Gson|ViewEntity' .claude/agents/*.md` returns nothing (T6, T8, T9)
- [ ] `grep -n 'hardcoded user-facing strings' .claude/agents/sdd-verify.md` returns nothing (T7)
- [ ] The four spec-phase agent definitions and `verify_prompt` instruct reading every file under
      `.claude/rules/`; `sdd-implement.md` and `kotlin-ktlint.md` do not (T7, T9)
- [ ] `bash scripts/test/rules-test.sh` exits 0 on macOS (bash 3.2, BSD tools) and Linux (GNU tools) (T5)
- [ ] For `ui-strings.md` above, `sync-rules` writes `.github/instructions/ui-strings.instructions.md`
      whose frontmatter is exactly `applyTo: "**/presentation/**,**/res/values/**"` and whose
      fourth line is the GENERATED marker (T2, T10)
- [ ] Block list, flow list, single string and comma-separated string forms of the same two globs
      each produce the same `applyTo` value (T1, T2, T5)
- [ ] A rule with no frontmatter, and a rule whose frontmatter has no `paths`, each produce
      `applyTo: "**"` with no warning (T1, T2, T5)
- [ ] A file whose `---` block starts on line 2 or later is treated as having no frontmatter:
      `applyTo: "**"`, the block kept in the body, no warning (T1, T5)
- [ ] Each unparseable case of §3.3 (no closing `---`, empty `paths:`, unbalanced flow list, empty
      item) produces a warning naming the file and the reason, an `applyTo: "**"` file, and exit 0
      when no other file failed (T1, T2, T5)
- [ ] A rule with the block list item `  - "src/*.{ts,tsx}"` makes `sync-rules` exit 1, names the
      file and the pattern, and writes no file for it (T1, T2, T5)
- [ ] `.claude/rules/a/b.md` together with `.claude/rules/a-b.md` makes `sync-rules` exit 1 naming
      both, and writes neither (T2, T5)
- [ ] A second `sync-rules` run with unchanged sources leaves `git diff` empty (T2, T5)
- [ ] Deleting a rule and re-running removes its generated file; a hand-written
      `.github/instructions/manual.instructions.md` without the marker is untouched (T2, T5)
- [ ] After editing a rule without running `sync-rules`, a Copilot run prints the drift warning
      naming the stale file, and still runs (T4)
- [ ] `kit/manifest.txt` contains `scripts/lib/rules.sh` and no path under `.claude/rules/` or
      `.claude/skills/` (T11)
- [ ] A fresh `install.sh` into an empty git repository produces a working `./scripts/sdd sync-rules`
      that prints "nothing to sync" (T11)
- [ ] Every `kit/sdd-usage.md` change in §3.8 is present, and the sentence "are stack-independent
      and usually need no change" no longer appears (T12)
- [ ] The other four documentation files contain their §3.8 changes (T13)
- [ ] Live check 1: `sdd verify` on a fixture spec whose §Contracts binds a feature Repository
      with `@Singleton` returns `VERIFY: FAIL` and cites `di.md` (T14)
- [ ] Live check 2: `sdd verify` on a fixture spec whose task hardcodes a user-facing string in a
      presentation file returns `VERIFY: FAIL` and cites `ui-strings.md` (T14)
- [ ] Live check 3: using the §1 probe method in this repository with the sonnet model, a subagent
      that reads only `spec.md` and a `**/data/**` file does not receive `ui-strings.md`, and one
      that then reads a `**/presentation/**` file does (T14)

## 8. Open Decisions (Alignment)
<!-- `./scripts/sdd align` writes the questions here and fills in your answers.
     Format (parsed by the script):
     1. **Question:** <question>
        - **Answer:** <answer> -->

## 9. Deviations from CLAUDE.md
None

## 10. Changelog
| Date | Status | Change |
|------|--------|--------|
| 2026-10-19 | draft | Refactor planned |

## Critique Log
<!-- `./scripts/sdd critique` appends one row per round. Reports: ./critique/round-N.md -->

| Round | Score | Critical | Major | Verdict | Report |
|-------|-------|----------|-------|---------|--------|

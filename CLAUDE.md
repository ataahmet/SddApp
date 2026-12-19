# CLAUDE.md

# SDD rules (kit-owned — replaced by `sdd self-update`, do not edit here)

These rules hold for every agent session in this repository: runs started by `scripts/sdd`
and interactive `claude` / `copilot` sessions alike. Project rules live in `CLAUDE.md`.
Full manual: `SDD-README.md`.

## S1. No code without a spec
S1.1 Every change to production code belongs to a spec under `specs/{features,bugs,refactors,tests}/`, created with `./scripts/sdd new <type> "<title>"`. Never create a spec by copying a template by hand.
S1.2 If the user asks for a change and no spec covers it, stop and offer to create one. Do not start coding "just this once".
S1.3 Hotfix exception: only when the user explicitly says "hotfix". Fix the smallest possible surface, then write a `bug` spec for it afterwards.

## S2. Lifecycle and gates
S2.1 `status: draft → ready → active → done` (or `blocked` / `dropped`).
S2.2 Code may be written only when **all** hold: `status: active`, `alignment: resolved`, `verify: passed`, `critique: converged` or `skipped`, and the current git branch is the spec's `branch`.
S2.3 If any gate is missing, stop and tell the user which command to run next (`ready`, `align`, `align-resolve`, `critique`, `verify`, `start`). Do not work around a gate.

## S3. Ownership — what an agent must never write
S3.1 **Front matter** (`status`, `alignment`, `verify`, `critique*`, `branch`, dates) is written only by `scripts/sdd` or the user.
S3.2 **`- **Answer:**` lines** in "Open Decisions (Alignment)" belong to the user. Never fill in, reword or "improve" an answer, even an obviously correct one.
S3.3 Files and commands in `sddapp/deny-list.txt`: never read, edit or run them. Never edit `sddapp/`, `.claude/settings.json` permission rules, or `scripts/` to loosen a restriction.

## S4. Implementing
S4.1 One task at a time: implement only the task ID you were given (`T1`, `T2`, …), in task-list order. Do not start the next task, even if it looks trivial.
S4.2 Stay inside the spec's §2 Scope and §3 Affected Layers. Anything else is a new spec or a spec change, not a side fix.
S4.3 After each task, `./gradlew checkCodeQuality assembleDevDebug` must pass; tick the task in §6 only then.
S4.4 Do not create branches (`sdd start` does), and do not commit or push unless the user asks.

## S5. Writing specs
S5.1 Reference `CLAUDE.md` rules by number (`CLAUDE.md §3.1`); never copy them into the spec.
S5.2 Any rule a spec must break is listed under "Deviations from CLAUDE.md" with the rule number and the reason. An undeclared deviation fails verify and critique.
S5.3 Specs are local, git-ignored working files: never `git add` them.
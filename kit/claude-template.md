# CLAUDE.md

<!-- Fill in the three sections below for this project before the first spec:
     put project rules in .claude/rules/; see SDD-README.md, "6. Adapt the project rules". -->

## Architecture & Data Flow

## Technology

## Dependency Injection

## Spec-Driven Development
- All new work starts with a spec under `specs/` (from the `specs/templates/` template). The spec is written/read before writing code (except hotfixes).
- If a deviation from these rules is needed, it is justified under the "Deviations from CLAUDE.md" heading in the spec.
- **Agent rule (non-negotiable):** Do not write code without reading the spec / checking `status`. Do not write code to a `draft`/`blocked` spec.

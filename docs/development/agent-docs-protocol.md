# Agent Documentation Protocol

This protocol turns the ADR rule into operational steps for coding agents.
Follow it whenever a task touches `docs/` or `docs/decisions/`.

## Where Work Lives

- Active plans, investigations, and completed-work handoffs live in GitHub Issues and PRs (historical archives remain in git history).
- Living architecture, API, correctness, and performance documentation lives in `docs/`.
- Architectural decision records (ADRs) live in `docs/decisions/`.

## Closing Significant Work

When closing a significant issue or multi-PR effort:

1. Decide whether an ADR is required (see criteria below).
2. If required, add or update an ADR in `docs/decisions/` and link it from `docs/README.md`.
3. Update any affected living docs in `docs/` in the same commit.
4. Run `bash scripts/check-docs.sh` to verify links, index coverage, and symbol references.

## When An ADR Is Required

Create a new ADR, update an existing ADR, or mark an older ADR superseded when
the closed work:

- changes public API or public contracts
- deprecates or removes a package, subsystem, parser path, or documented
  workflow
- resolves a large GitHub issue or multi-PR effort whose rationale should
  remain discoverable
- establishes a reusable design policy or maintenance rule
- reverses, supersedes, or materially qualifies an earlier ADR
- chooses not to implement something after investigation

## When No ADR Is Needed

Do not create a new ADR for mechanical work:

- implementing an already accepted ADR without changing its boundary
- small bug fixes with local rationale captured by tests and commit messages
- typo fixes, doc index updates, or generated-interface refreshes
- follow-up patches that do not change the prior decision

## ADR Shape

Use this minimum structure:

```md
# ADR: <Decision Title>

**Date:** YYYY-MM-DD
**Status:** Proposed | Accepted | Superseded
**Issue / PR:** #<number>

## Context

## Decision

## Rationale

## Consequences
```

If the ADR supersedes another ADR, add a `**Supersedes:**` line.

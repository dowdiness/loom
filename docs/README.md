# Documentation Index

Navigation map for Loom. Package-level usage lives in each module's `README.mbt.md`; framework-wide docs live here.

> **Rules:** Update this index when adding/moving/removing `.md` files · Keep plans & investigations in GitHub Issues/PRs · Keep `README.md` ≤60 lines.

## Start Here

- [README.md](../README.md) — monorepo overview and Quick Start
- [core/loom/README.mbt.md](../core/loom/README.mbt.md) · [core/seam/README.mbt.md](../core/seam/README.mbt.md) · [core/reactive/README.mbt.md](../core/reactive/README.mbt.md) — core packages
- [GitHub Issues](https://github.com/dowdiness/loom/issues?q=is%3Aissue+is%3Aopen+label%3Akind%3Atracker) · [CHANGELOG.md](../CHANGELOG.md) — active workstreams and releases

## Guides (`guides/`)

- [guides/choosing-a-parser.md](guides/choosing-a-parser.md) — choosing between `parse_once`, `@loom.Parser`, and `@loom_reactive.Parser`
- [guides/writing-a-grammar.md](guides/writing-a-grammar.md) — authoring grammars (`Language`, `SyntaxContext`) and lexer guidelines
- [guides/projection-guide.md](guides/projection-guide.md) — CST → IR → semantic model projection and `*Proj` accessors
- [guides/cst-traversal-idioms.md](guides/cst-traversal-idioms.md) — `SyntaxNode` queries, `CstFold`, and position-independent walks
- [guides/last-good-semantic-attachment.md](guides/last-good-semantic-attachment.md) — `keep_last_good` (`Candidate`/`Verdict`) pattern
- [guides/authoring-only-integration.md](guides/authoring-only-integration.md) — authoring-time editor integration boundary

## Reference (`reference/` & packages)

- [reference/loom-api-specification.md](reference/loom-api-specification.md) — MoonBit 1.0 `loom` API specification (also [`core/loom/pkg.generated.mbti`](../core/loom/pkg.generated.mbti))
- Diagnostics: [`libs/diagnostic/core`](../libs/diagnostic/core/README.mbt.md) · [`moji`](../libs/diagnostic/moji/README.mbt.md) · [`pretty`](../libs/diagnostic/pretty/README.mbt.md) · [`text_change`](../libs/diagnostic/text_change/README.mbt.md) · [`libs/moji`](../libs/moji/README.mbt.md)
- Editor bridge: [`packages/codemirror`](../packages/codemirror/README.md) · [`examples/codemirror-json`](../examples/codemirror-json/README.md) · [`tools/loomgen`](../tools/loomgen/README.md)
- Grammars & examples: [`lambda`](../grammars/lambda/README.mbt.md) ([API](../grammars/lambda/API.md)) · [`json`](../grammars/json/README.mbt.md) · [`markdown`](../grammars/markdown/README.mbt.md) ([IR](../grammars/markdown/docs/markdown-ir.md), [angle CST](../grammars/markdown/docs/typed-angle-cst-compatibility.md), [perf contract](../grammars/markdown/docs/full-parse-contract.md)) · [`css`](../grammars/css/) · [`html`](../grammars/html/README.mbt.md) · [`jsx`](../grammars/jsx/README.mbt.md) · [`moonbit`](../grammars/moonbit/README.md) · [`json-settings`](../examples/json-settings/README.mbt.md) · [`graph-dsl`](../examples/graph-dsl/README.mbt.md)

## Architecture (`architecture/`)

- [architecture/overview.md](architecture/overview.md) — layered workspace diagram and principles
- [architecture/pipeline.md](architecture/pipeline.md) — edit → re-lex → incremental reuse → `ParseSnapshot`
- [architecture/seam-model.md](architecture/seam-model.md) — `CstNode`/`SyntaxNode` two-tree model and three-layer query API
- [architecture/glossary.md](architecture/glossary.md) — canonical parser-core ownership and CST metadata vocabulary
- [architecture/block-reparse.md](architecture/block-reparse.md) — block reparse architecture
- [architecture/polymorphism-patterns.md](architecture/polymorphism-patterns.md) — generics vs. trait objects vs. closure structs
- [architecture/correctness.md](architecture/correctness.md) — correctness invariants and differential verification

## Performance (`performance/`)

- [performance/benchmarks.md](performance/benchmarks.md) — benchmark results and measurement guide
- [performance/grammar-design-for-incremental.md](performance/grammar-design-for-incremental.md) — grammar shapes for subtree reuse
- [performance/incremental-overhead.md](performance/incremental-overhead.md) — incremental overhead analysis
- Baselines & scripts: [bench-baseline.tsv](performance/bench-baseline.tsv) · [bench-detector-policy.tsv](performance/bench-detector-policy.tsv) · [scripts/bench-check.sh](../scripts/bench-check.sh)

## Active ADRs (`decisions/`)

Active ADRs referenced by current code and docs (older pre-1.0 ADRs remain in git history):

- [2026-12-31 — Parser-directed lexing](decisions/2026-12-31-parser-directed-lexing.md) · [2026-12-31 — Markdown block structure before inline](decisions/2026-12-31-markdown-block-structure-before-inline.md) (proposed) · [2026-12-29 — Document-wide definitions](decisions/2026-12-29-document-wide-definitions.md) · [2026-12-25 — Typed parser state & max depth](decisions/2026-12-25-typed-parser-state-and-max-depth.md) · [2026-12-23 — Strict causal identity](decisions/2026-12-23-strict-causal-identity-matching.md) · [2026-12-21 — Last-good model API](decisions/2026-12-21-last-good-model-api.md)
- [2026-12-13 — Reactive `derive_ast` ownership](decisions/2026-12-13-reactive-derive-ast-ownership.md) · [2026-12-13 — Chunked stateful lexer](decisions/2026-12-13-chunked-stateful-lexer-and-markdown-read-extents.md)
- [2026-07-10 — Remove `emit_grammar`](decisions/2026-07-10-remove-emit-grammar-code-generator.md) · [2026-07-06 — Markdown inline native-only](decisions/2026-07-06-markdown-inline-native-only.md) · [2026-06-16 — MarkdownIR perf policy](decisions/2026-06-16-markdown-ir-performance-policy.md)
- [2026-06-11 — Separated-list boundary](decisions/2026-06-11-separated-list-boundary-model.md) · [2026-05-29 — Stable projection identity](decisions/2026-05-29-stable-semantic-projection-identity.md) · [2026-05-25 — Direct CST projection queries](decisions/2026-05-25-direct-cst-projection-queries.md)
- [2026-03-15 — TokenStage memo](decisions/2026-03-15-reintroduce-token-stage-memo.md) · [2026-03-14 — `physical_equal` interner](decisions/2026-03-14-physical-equal-interner.md)

## Development (`development/`)

- [development/managing-modules.md](development/managing-modules.md) · [development/agent-docs-protocol.md](development/agent-docs-protocol.md) · [development/agent-readiness.md](development/agent-readiness.md) · [development/generated-artifact-integrity.md](development/generated-artifact-integrity.md)

# Documentation Index

Navigation map for the incremental parser. Start here, go one level deeper for detail.

> **Maintenance rules:** (1) Update this file in the same commit as any `.md` add/move/remove.
> (2) Track implementation plans, investigations, and completed work in GitHub issues/PRs (git history holds past archives) rather than committing transient plans under `docs/`.
> (3) Create or update an ADR in `decisions/` only for lasting API, contract, or architectural policy decisions (older ADRs are preserved in git history).
> (4) Keep `README.md` ≤60 lines and `ROADMAP.md` ≤450 lines — extract details into sub-docs.

---

## Start Here

New to loom? Read in this order:

1. [../README.md](../README.md) — monorepo landing, what each module does
2. [../CONTEXT.md](../CONTEXT.md) — canonical parser-core ownership vocabulary
3. [../core/loom/README.mbt.md](../core/loom/README.mbt.md) — `dowdiness/loom` package: install, Quick Start, public API
4. [architecture/overview.md](architecture/overview.md) — layer diagram and architectural principles
5. [api/choosing-a-parser.md](api/choosing-a-parser.md) — choosing between `parse_once`, `Parser`, and `@loom_reactive.Parser`
6. [../grammars/lambda/](../grammars/lambda/) — a complete grammar as reference

Going deeper:

- [../ROADMAP.md](../ROADMAP.md) — phase status and future work
- [../CHANGELOG.md](../CHANGELOG.md) — user-facing changes

## API Reference

Framework-level:

- [../libs/diagnostic/core/README.mbt.md](../libs/diagnostic/core/README.mbt.md) — parser-independent structured diagnostics, source resolution, rendering, and fixes
- [../libs/diagnostic/moji/README.mbt.md](../libs/diagnostic/moji/README.mbt.md) — opt-in grapheme-aware display-cell rendering for structured diagnostics
- [../libs/diagnostic/pretty/README.mbt.md](../libs/diagnostic/pretty/README.mbt.md) — opt-in width-aware Unicode report layouts with semantic annotations
- [../libs/diagnostic/text_change/README.mbt.md](../libs/diagnostic/text_change/README.mbt.md) — opt-in adapter converting `DiagnosticFix` to `ChangeSet` and remapping ranges, spans, and diagnostic labels across edits
- [api/choosing-a-parser.md](api/choosing-a-parser.md) — choosing between `Language::parse_once`, `@loom.Parser`, and `@loom_reactive.Parser`
- [api/loom-api-specification.md](api/loom-api-specification.md) — MoonBit 1.0 `loom` API specification
- [api/api-contract.md](api/api-contract.md) — `@loom_reactive.Parser` API contract and stability guarantees
- [api/imperative-api-contract.md](api/imperative-api-contract.md) — `@loom.Parser` (non-reactive incremental engine) API contract
- [api/projection-guide.md](api/projection-guide.md) — CST → private IR → semantic model projection guide, including direct CST shape validation
- [api/cst-traversal-idioms.md](api/cst-traversal-idioms.md) — the three CST traversal idioms (`SyntaxNode` direct queries / `CstFold` / position-independent `CstElement` combinators) and when to use which
- [api/authoring-only-integration.md](api/authoring-only-integration.md) — keep Loom-backed editor diagnostics/projections behind an authoring facade without leaking into runtime packages
- [../core/reactive/README.mbt.md](../core/reactive/README.mbt.md) — `dowdiness/loom_reactive` guide: shared lifecycle and decision guide for `@loom_reactive.SyntaxView` (`view`) vs. `@loom_reactive.LastGood` (`keep_last_good`)
- [api/last-good-semantic-attachment.md](api/last-good-semantic-attachment.md) — `keep_last_good`: analyzer `Candidate`/`Verdict`, eager settlement order, `EditHistory` (`Recorded`/`Lost`), reentrancy and `detach` lifetime
- [api/markdown-typed-angle-cst-compatibility.md](api/markdown-typed-angle-cst-compatibility.md) — package-wide #891 typed-angle CST compatibility inventory
- [../core/loom/pkg.generated.mbti](../core/loom/pkg.generated.mbti) — generated `.mbti` signatures for the `@loom` facade

Editor integrations:

- [../packages/codemirror/README.md](../packages/codemirror/README.md) — `@dowdiness/loom-codemirror` CodeMirror 6 integration package (Wasm/JS bridge, incremental edits, diagnostics)
- [../examples/codemirror-json/README.md](../examples/codemirror-json/README.md) — interactive JSON editor demo wiring `grammars/json` with `@dowdiness/loom-codemirror`

Language-specific:

- [api/reference.md](api/reference.md) — **Lambda example** public API (parse / tokenize / pretty-print / `Term`)

---

## Architecture & Design

Understanding how the layers fit together. Principles only — no specific types/fields/lines.

- [architecture/overview.md](architecture/overview.md) — layer diagram, architectural principles
- [architecture/pipeline.md](architecture/pipeline.md) — parse pipeline step by step
- [architecture/markdown-ir.md](architecture/markdown-ir.md) — MarkdownIR responsibilities, identity boundary, invariants, anti-CST-cloning rule, extension scope, and M0/M1 exit criteria
- [architecture/language.md](architecture/language.md) — grammar, syntax, Token/Term data types
- [architecture/seam-model.md](architecture/seam-model.md) — `CstNode`/`SyntaxNode` two-tree model
- [architecture/generic-parser.md](architecture/generic-parser.md) — authoring grammars with `Language[T, K]` and `SyntaxContext[T, K, S, N]`
- [architecture/goal-token-source.md](architecture/goal-token-source.md) — low-level opt-in parser-directed goal tokenization overlay on TokenBuffer; explicit goal caches/steps, invalidation, and reuse-suppression, with no standard Grammar/factory auto-wiring
- [architecture/lexer-guidelines.md](architecture/lexer-guidelines.md) — preferred lexer cursor, `StringView`, and Unicode-safe offset patterns
- [architecture/polymorphism-patterns.md](architecture/polymorphism-patterns.md) — choosing between generic, trait object, struct-of-closures, defunctionalization
- [architecture/block-reparse.md](architecture/block-reparse.md) — Block Reparse Architecture
- [architecture/egraph-vs-egglog.md](architecture/egraph-vs-egglog.md) — EGraph vs Egglog: when to use which, how Canopy uses both
- [architecture/markdown-execution-roadmap.md](architecture/markdown-execution-roadmap.md) — dependency order for MarkdownIR editor compatibility, CommonMark block/inline work, incremental conformance hardening, and the independent loomgen lane

- [grammar_ir_contract.md](grammar_ir_contract.md) — strict LL(1) alternation contract for the `#loom.rule` / `--grammar-ir` subset: disjoint FIRST sets enforced at generation time, `@fragment` escape hatch for non-LL(1) patterns, decision rationale (issue #540)
### Architecture Decisions (ADRs)

Active ADRs referenced by current code and docs (older pre-1.0 ADRs remain in git history):

Short records of the *why* behind significant design choices. Most recent first.

- [decisions/2026-12-25-typed-parser-state-and-max-depth.md](decisions/2026-12-25-typed-parser-state-and-max-depth.md) — **Accepted** typed `SyntaxContext[T, K, S, N]` inherited state and node-local `key? : N` with value-replacement `with_state` / exact `Eq`, `Language::stateful` erasure, and reuse-aware `max_depth` / `depth_exceeded()` (#1084, #1087, #1089)
- [decisions/2026-12-23-strict-causal-identity-matching.md](decisions/2026-12-23-strict-causal-identity-matching.md) — **Accepted** generic `IdentityBaseline[Key, Id]`, symmetrical `follow_untouched` / `follow_or_rescue` + `surviving_after` / `reconcile_exact`, consistent `ChangeError` boundaries, and explicit `EditHistoryLimit::KeepWhileNeeded(recent~)` compaction (#1053)
- [decisions/2026-12-21-last-good-model-api.md](decisions/2026-12-21-last-good-model-api.md) — **Accepted** `keep_last_good` / `LastGood` / `Candidate` / `EditHistory` vocabulary, eager core-owned settlement (amends 2026-09-12 timing), and intention-named `IdentityBaseline::{follow_edits, rematch_by_unique_key}`
- [decisions/2026-12-13-reactive-derive-ast-ownership.md](decisions/2026-12-13-reactive-derive-ast-ownership.md) — **Accepted** value-level immutability by construction (`ReadOnlyArray[T]` for all exposed AST/IR sequences) and `syntax_view`-backed `@loom_reactive.Parser::derive_ast` (#784)
- [decisions/2026-12-13-chunked-stateful-lexer-and-markdown-read-extents.md](decisions/2026-12-13-chunked-stateful-lexer-and-markdown-read-extents.md) — **Accepted** `LexEmitter[T]` / `StatefulLexer::chunked` API and `LineReader` read-extent-driven Markdown lexer (#972)
- [decisions/2026-07-10-remove-emit-grammar-code-generator.md](decisions/2026-07-10-remove-emit-grammar-code-generator.md) — **Accepted** remove `loomgen/emit_grammar.mbt` — code-generated parser is no longer justified because `@grammar.interpret` reached full throughput parity (flat incremental B/A=0.95×, deep incremental B/A=0.91×); supersedes the 2026-06-22 gate
- [decisions/2026-07-06-markdown-inline-native-only.md](decisions/2026-07-06-markdown-inline-native-only.md) — **Accepted** Markdown inline parsing stays permanently `@native` host code; loomgen targets the CommonMark block subset but does NOT generate inline (emphasis is a non-context-free delimiter-stack, link reference definitions are document-global two-pass) — keeping the IR data-only per #541; won't-generate, not deferred (#642, #608)
- [decisions/2026-06-16-markdown-ir-performance-policy.md](decisions/2026-06-16-markdown-ir-performance-policy.md) — **Accepted** MarkdownIR performance, memoization, and eager/lazy policy; MarkdownIR is built lazily on demand and is not memoized by position-independent `CstFold` because it stores absolute source origins
- [decisions/2026-06-11-separated-list-boundary-model.md](decisions/2026-06-11-separated-list-boundary-model.md) — **Accepted** N-separators→N+1-slots boundary model shared by the seam projection grouping helper and the `ParserContext::separated_list` combinator; empty slots stay represented
- [decisions/2026-05-29-stable-semantic-projection-identity.md](decisions/2026-05-29-stable-semantic-projection-identity.md) — **Accepted** leaf-level helper preserves semantic projection IDs across edit windows and malformed-input recovery
- [decisions/2026-05-25-direct-cst-projection-queries.md](decisions/2026-05-25-direct-cst-projection-queries.md) — **Accepted** projection-friendly direct CST query helpers for safer semantic validation
- [decisions/2026-03-15-reintroduce-token-stage-memo.md](decisions/2026-03-15-reintroduce-token-stage-memo.md) — reintroduce TokenStage memo with position-independent equality (reverses 2026-02-27 removal)
- [decisions/2026-03-14-physical-equal-interner.md](decisions/2026-03-14-physical-equal-interner.md) — `physical_equal` in `CstNode::Eq`/`CstToken::Eq` to fix O(n²) interner equality on nested trees; updated for #61 source-span tokens

---

## Correctness

- [correctness/CORRECTNESS.md](correctness/CORRECTNESS.md) — correctness goals and verification

## Performance

- [performance/markdown-full-parse-contract.md](performance/markdown-full-parse-contract.md) — active Markdown cold-path stage definitions, deployment objectives, mixed-corpus acceptance rows, regression policy, and correctness boundary
- [performance/PERFORMANCE_ANALYSIS.md](performance/PERFORMANCE_ANALYSIS.md) — benchmarks and analysis
- [performance/bench-baseline.tsv](performance/bench-baseline.tsv) — machine-readable baseline for `scripts/bench-check.sh`
- [performance/bench-detector-policy.tsv](performance/bench-detector-policy.tsv) — versioned gated/informational benchmark eligibility policy used by `scripts/bench-check.sh`
- [performance/incremental-overhead.md](performance/incremental-overhead.md) — incremental parser overhead analysis and straightforward waste elimination opportunities
- [performance/grammar-design-for-incremental.md](performance/grammar-design-for-incremental.md) — grammar shapes that help/hurt incremental parsing: flat > left-recursive > balanced > right-recursive
- [../BENCHMARKS.md](../BENCHMARKS.md) — benchmark results and raw data (root-level)
- [../scripts/bench-check.sh](../scripts/bench-check.sh) — regression guard (`--update` to refresh baseline)

---

## Contributor

- [development/managing-modules.md](development/managing-modules.md) — multi-module workflow, per-module development, publishing to mooncakes.io
- [development/agent-docs-protocol.md](development/agent-docs-protocol.md) — coding-agent workflow for completing plans, deciding when ADRs are required, and keeping the docs index consistent
- [development/agent-readiness.md](development/agent-readiness.md) — two-step `ready-for-agent` certification policy, validator, audit workflow, and manual/security guidance
- [development/generated-artifact-integrity.md](development/generated-artifact-integrity.md) — explicit tracked artifact sets and deletion-safe regeneration checks
- [../tools/loomgen/README.md](../tools/loomgen/README.md) — code generator for loom language plumbing (`#loom.*` annotated Token → `syntax_kind.g.mbt`)

### Examples

Each example demonstrates a different `@loom.Language` feature axis:

- [../grammars/css/](../grammars/css/) — `#loom.rule` EBNF syntax `~` (Emit), `!` (EmitOr), `@until` (ErrorUntil) with parity-verified CSS declaration-list grammar
- [../grammars/lambda/README.mbt.md](../grammars/lambda/README.mbt.md) — typed `SyntaxNode` views, classical recursive descent
- [../grammars/json/README.mbt.md](../grammars/json/README.mbt.md) — `Lexer::stateless`, `CstFold`, and pretty-printing
- [../examples/json-settings/README.mbt.md](../examples/json-settings/README.mbt.md) — checked last-good semantic projection attachment (pure derived + imperative `settle`)
- [../grammars/markdown/README.mbt.md](../grammars/markdown/README.mbt.md) — CommonMark 0.31.2 parser with `Lexer::chunked`, detached `Document`, and `IncrementalParser`
- [../grammars/jsx/README.mbt.md](../grammars/jsx/README.mbt.md) — streaming-prefix error recovery, truncation-preserving lexer/parser/AST (canopy JSX plan Phase 1)
- [../grammars/moonbit/README.md](../grammars/moonbit/README.md) — official MoonBit lexer adapter + coarse Loom CST skeleton
- [../examples/graph-dsl/README.mbt.md](../examples/graph-dsl/README.mbt.md) — source-map/token-role graph authoring example with graph-operation lowering
- [../grammars/lambda/ROADMAP.md](../grammars/lambda/ROADMAP.md) — lambda grammar expansion plans, CRDT exploration

### Sibling Utility Modules

- [../libs/moji/README.mbt.md](../libs/moji/README.mbt.md) — UAX #29 grapheme cluster + word boundary segmentation, UTF-16 indexed

# Roadmap: dowdiness/loom — Incremental Parser Framework

**Updated:** 2026-12-30
**Status:** Active — Loom 1.0 core, Coordinate-Frame Purity (`#1120`), Diagnostics Composition (`#1137`), and Markdown definition-aware parsing (`#1147`/`#1148`) shipped; focus is now on incremental performance recovery (`#1138`/`#1139`), differential verification (`#1103`), CommonMark edge cases (`#1149`–`#1153`), and the 1.0 cut
**Goal:** A reusable, language-agnostic incremental CST parser framework for MoonBit. Any grammar plugs in via `Language[T, K]` and `SyntaxPolicy` and gets lossless CSTs, error recovery, subtree reuse, reactive pipelines, structured diagnostics, and CodeMirror 6 editor export.

---

## Target Architecture

Layer diagram and architectural principles:
[docs/architecture/overview.md](docs/architecture/overview.md) (single source of truth).

The workspace follows a single-direction dependency DAG:
`libs/` (`moji`, `pretty`, `viz`, `diagnostic/*`) ← `core/` (`seam`, `loom`, `reactive`) ← `grammars/` / `examples/` / `packages/codemirror`.

---

## Completed Milestones (2026)

| Milestone | Completed | Key Highlights |
|-----------|-----------|----------------|
| Core Foundations (Phases 0–7) | 2026-02 – 03 | Incremental lexer, `seam` red-green CST, error recovery, subtree reuse, `NodeInterner`, typed `SyntaxNode` views, reactive pipeline |
| Zero-Copy Span CST (`#61`, `#186`, `#187`) | 2026-05 | Span-backed `CstToken`, parser-owned token-span rebase, structural `CstNode` equality |
| Loom 1.0 Rewrite & CI Ratchets (`#976`–`#1046`) | 2026-12 | 4-package `loom` rewrite, lazy `Iter` queries, single-pass `TreeBuilder`, `--deny-warn`, zero-constructor & zero-`#warnings` ratchets, stdlib QuickCheck, `#valtype SyntaxView[T]` |
| Reactive Extraction & Draft/LastGood (`#1073`, `#1090`, `#1092`) | 2026-12 | Extracted `dowdiness/loom_reactive` (`core/reactive`), `Draft` staging with `O(1)` commit promotion, `LastGood::apply_if_accepted`, typed `SyntaxContext` state (`#1087`, `#1091`) |
| Grammar API Purification (`#1097`–`#1102`) | 2026-12-26 | Unified `Language` / `TokenKinds` / `SyntaxKinds`, abstract `SyntaxPolicy::error_kinds`, default `token_kind` emission, orthogonal `kind?`/`immediately?`, unit `Token::Error` across all grammars |
| Editor Export & CodeMirror 6 Bridge (`#1104`, `#1117`) | 2026-12-26 – 27 | `core/seam` `TreeExportSpec` & `FlatTree` export, `@dowdiness/loom-codemirror` (`FlatTreeCursor`, `lint`, `utf16`), `examples/codemirror-json` JS FFI & E2E tests |
| Incremental Lexer & Rollback Soundness (`#1116`, `#1118`, `#1122`, `#1125`, `#1127`) | 2026-12-27 – 28 | Abstract `LexCursor` with sparse `extra_lookaheads` & `O(log k)` rewind, unified `StatefulLexer::chunked`, exact source coverage (`#1126`), `RawEvent::WrapStart` rollback, lossless `Recover` unwind, `O(1)` `last_completed_marker_id` wrap boundary guard |
| Coordinate-Frame Purity & Embedded Parsing (`#1120`, `#1121`, `#1123`, `#1128`, `#1132`) | 2026-12-28 – 29 | Pure 0-relative `TreeExportSpec` on `CstNode` + CM6 `parseMixed`; `TextProjection` / `OffsetProjection` / `Diagnostic::project`; opaque `Lexer` + `Lexer::whole_source`; `ProjectedSnapshot[P]`, `partition_host_changes`, `AnchoredParser`, and `AnchoredDraft` (closes `#1054`) |
| MoonBit 1.0.0-rc3, Diagnostics & Docs Cleanup (`#1131`, `#1133`, `#1135`, `#1136`, `#1137`) | 2026-12-28 – 29 | Upgraded to MoonBit `1.0.0-rc3` with abstract opaque types (`#1136`), added `Spanned` / `DiagnosticLog` / `DiagnosticSet` composition helpers (closes `#1055`), and slimmed docs into a Diátaxis layout with `AGENTS.md -> CLAUDE.md` |
| Markdown Parser Purification & Definition-Aware Links (`#1140`–`#1142`, `#1146`–`#1148`) | 2026-12-29 | `SyntaxContext::node_as` single-pass Setext/paragraph parsing, nesting depth guard against stack overflow (closes `#1093`), document-wide parser definitions (`#1147`), unified `ListItemNode` paragraphs & GFM task lowering (`#1146`), and parser-decided links with known definitions (`#1148`) |

---

## Active Workstreams

### 1. Performance Regression Recovery & Browser Runtime Optimization (`#1138`, `#1139`, `#1145`)
- [ ] **#1138**: Investigate and fix 10–50× Markdown incremental parse and edit-cycle benchmark regression since the Loom 1.0 migration (tracked alongside `#1130`)
- [ ] **#1139**: Investigate and fix 2–4× Markdown block lowering and isolated AST fold regression
- [ ] **#1145**: Browser runtime optimization for the Markdown parser (`IncrementalUpdater` and WasmGC dual distribution)

### 2. Incremental Equivalence & Differential Verification (`#1103`)
Strengthen `incremental_parse(history) ≡ full_parse(final)` across multi-step edit histories:
- [ ] **#1108 / #1109**: Replay and shrink multi-step edit histories against fresh parses across all 8 grammars
- [ ] **#1110**: Compare `Draft` and `LastGood` transitions against a history-aware reference model
- [ ] **#1111 / #1112**: Verify lexer state, sparse `ReuseMeta`, cache transparency, and guard mutation checks
- [ ] **#1107**: Document syntax equivalence, history-dependent behavior, and cache transparency
- [ ] **#1113 / #1114**: Bounded investigations — `DamageRange` property verification and native coverage-guided fuzzing

### 3. Markdown Hardening & 1.0 Cut
- [ ] **CommonMark edge-case bugs**: `#1149` (code span after escaped backtick), `#1150` (multi-line reference definitions in block quotes), `#1151` (code span continuation indentation), `#1152` (link title continuation indentation/CR), `#1153` (trailing tabs)
- [ ] **Markdown architecture & highlighting**: `#1119` (eliminate duplicated container-state tracking between lexer and block parser, follow-up to `#1078` & `#1118`), `#1095` (emit `LinkLabelNode` and `LinkDestinationNode` inside `LinkNode`)
- [ ] **1.0 API freeze & publication**: Freeze public APIs of `core/seam`, `core/loom`, `core/reactive`, and `libs/diagnostic` once `#1138`/`#1139` and `#1103` clear; publish stable Mooncakes and `@dowdiness/loom-codemirror` packages

---

## Deferred & Non-Goals

1. **Speculative CST traversal traits (`#59`, `#60`, `children_iter`)**: Deferred under the "require a concrete consumer with a measured perf wall" rule.
2. **Full parser-generator DSL (`tools/loomgen`)**: Hand-written recursive descent over `SyntaxContext` remains the production path; `loomgen` stays scoped to mechanical code generation (`SyntaxKind::all_kinds()`, typed views, export specs) unless a concrete deep-grammar consumer motivates broader emission (`#560`, `#608`, `#614`, `#637`).
3. **GLR or Earley parsing**: Unambiguous grammars do not need generalized parsing.
4. **Language Server Protocol (LSP)**: An LSP layer sits on top of the CST and diagnostics; out of scope for this repository.
5. **Evaluation / type checking**: Downstream consumers build semantic passes over typed `SyntaxNode` views and `core/reactive`.

---

## Cross-Cutting Invariants & Stabilization Criteria

1. **Incremental Equivalence**: For any edit sequence, `incremental_parse(history)` produces a CST structurally identical to `full_parse(final)`.
2. **Lossless Recovery**: Every input (including malformed, truncated, or random bytes) produces a lossless CST whose `text()` equals the input without panicking, including across `Recover` and `Backtrack` unwinds.
3. **Coordinate-Frame Purity**: `core/seam` and `core/loom` operate strictly in 0-relative local coordinates; host-document projection lives in `libs/diagnostic` and outer projection wrappers.
4. **Performance**: Single-character edits in typical documents complete in sub-millisecond incremental time, guarded by CI benchmarks on both `js` and `wasm-gc`.
5. **Clean Architecture & Contracts**: Single-direction dependency DAG, zero warnings (`--deny-warn`), zero interface drift (`.mbti`), and documented invariants for every public API (`#312`).

---

## References

### Architecture Inspiration
- [Roslyn's Red-Green Trees](https://ericlippert.com/2012/06/08/red-green-trees/)
- [rust-analyzer Architecture](https://github.com/rust-lang/rust-analyzer/blob/master/docs/dev/syntax.md)
- [swift-syntax](https://github.com/apple/swift-syntax)

### Incremental Parsing
- Wagner & Graham (1998) - [Efficient and Flexible Incremental Parsing](https://harmonia.cs.berkeley.edu/papers/twagner-parsing.pdf)
- [Lezer](https://lezer.codemirror.net/) — LR-based incremental parsing (inspiration and CM6 bridge target)
- [Tree-sitter](https://tree-sitter.github.io/) — Generated recursive descent with incrementality

### Error Recovery
- [Error Recovery in Recursive Descent Parsers](https://www.cs.tufts.edu/~nr/cs257/archive/donn-seeley/repair.pdf)
- [Panic Mode Recovery](https://en.wikipedia.org/wiki/Panic_mode)

### CRDT and Collaborative Editing
- Gentle et al. (2024) - [eg-walker: Mergeable Tree Structures](https://arxiv.org/abs/2409.14252)
- [diamond-types](https://github.com/josephg/diamond-types) — Rust reference implementation
- [Loro](https://loro.dev) — Production CRDT library; `TextDelta (Retain | Insert | Delete)`
- [Quill Delta format](https://quilljs.com/docs/delta/) — Retain/Insert/Delete with lengths

### MoonBit
- [MoonBit Language Reference](https://www.moonbitlang.com/docs/syntax)
- [MoonBit Core Libraries](https://mooncakes.io/docs/#/moonbitlang/core/)

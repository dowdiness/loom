# Architecture Overview

A compiler frontend usually throws away whitespace and comments during lexing, drops punctuation during parsing, and rebuilds the entire syntax tree on every edit. An editor needs the opposite: lossless source preservation for formatting and refactoring, fast recovery on half-typed code, and incremental updates that touch only the edited region.

Loom is organized as a layered MoonBit monorepo so each concern—text edits, diagnostics, lossless CST storage, incremental parsing, reactive caching, and individual languages—lives in its own module with strict one-way dependencies.

## Workspace Layers

```
grammars/  (lambda, json, markdown, moonbit, css, html, jsx)
examples/  (json-settings, graph-dsl)
tools/     (loomgen)
   │
   ▼
core/
  ├── loom   (Language, Lexer, SyntaxContext, Parser, CstFold, reactive, projection, testing)
  └── seam   (CstNode, CstToken, SyntaxNode, TreeBuilder, Interning, ElementQuery)
   │
   ▼
libs/ & vendor/
  ├── libs/diagnostic/{core,moji,pretty}  (SourceId, TextRange, Diagnostic, rendering)
  ├── libs/text-change                    (TextChange, ChangeSet)
  ├── libs/moji                           (UTF-16 grapheme and word boundaries)
  ├── libs/pretty                         (Wadler-Lindig layout printer)
  ├── libs/viz                            (DOT graph export)
  └── vendor/incr                         (Input, Derived, Runtime, Scope, Watch)
```

Dependencies flow strictly downward. `dowdiness/seam` knows nothing about parsers, lexers, or incremental runtimes. `dowdiness/loom` knows nothing about any specific programming language. `dowdiness/diagnostic` and `dowdiness/text_change` carry no dependency on Loom, so downstream tools can share diagnostics and edit batches without pulling in the parser engine.

## Why Each Layer Exists

### 1. Lossless CST Storage (`core/seam`)

If a syntax node stores its own start and end offsets, editing line 1 invalidates every node on lines 2 through 5,000. `seam` splits the tree in two:

- **Green nodes (`@seam.CstNode`, `@seam.CstToken`)** store structure, `RawKind`, cumulative `text_len`, `token_count`, error flags, and a content hash—never absolute offsets. Unchanged subtrees can be shared verbatim across revisions.
- **Red views (`@seam.SyntaxNode`, `@seam.SyntaxToken`)** wrap a `CstNode` with an absolute UTF-16 offset on demand, walking down from the root to compute spans and parent pointers.

See [Seam Two-Tree Model](seam-model.md) for the exact invariants.

### 2. Generic Incremental Engine (`core/loom`)

Every language supplies one `@loom.Language[T, K]` value combining a `@loom.Lexer[T]` and a recursive-descent parser over `@loom.SyntaxContext[T, K]`. From that single definition, Loom provides:

- **Edit-aware lexing**: `Lexer::Stateless` and `Lexer::Stateful` re-lex only the damaged slice of source text and stop once tokens (and lexer mode, for stateful lexers) synchronize with the previous stream. `Lexer::Batch` integrates external whole-file tokenizers.
- **Subtree reuse**: `ctx.node(kind, body)` checks whether the previous CST contains an untouched node of the same kind whose leading tokens and lookahead dependencies still match. On a hit, Loom splices the old `CstNode` directly into `@seam.TreeBuilder` in $O(1)$ without re-running `body`.
- **Error recovery**: Grammars keep parsing past syntax errors using `expect`, `recover`, `skip_until`, `skip_until_balanced`, and `bump_as_error`, returning a complete lossless CST alongside structured `@loom.DiagnosticSet` entries.
- **Snapshot coherence**: Every parse produces a `@loom.ParseSnapshot` pairing `source_id`, `source`, `syntax : @seam.SyntaxNode`, `diagnostics : @loom.DiagnosticSet`, `reuse_count`, and `revision`.

### 3. Reactive Graph and Projections (`core/loom/reactive`, `core/loom/projection`)

When an application attaches semantic analyses—type checking, name resolution, outline views, or document renderers—on top of a parser, recomputing everything after every keystroke wastes the incremental parse.

`@reactive.ReactiveParser` bridges `@loom.Parser` with `dowdiness/incr`:

- Edits publish one atomic `@loom.ParseSnapshot` inside an `incr` batch.
- Derived views (`syntax_tree()`, `diagnostics()`, `derive_ast(...)`) skip downstream recomputation whenever structural equality (`Eq`) holds.
- `watch_semantic(...)` maintains a last-good semantic model alongside live diagnostics when the user is mid-edit and semantic validation rejects the current snapshot.

For editors that need stable identities on projected leaves (such as headings, bindings, or diagram nodes) across edits and temporary syntax errors, `dowdiness/loom/projection` aligns old and new `LeafSpan` sequences through `IdentityBaseline[Id]` and `ChangeSet`.

### 4. Grammars and Application Examples (`grammars/`, `examples/`)

Each grammar under `grammars/` exercises a distinct parser capability:

- **`grammars/lambda`**: reference recursive-descent grammar with typed `SyntaxNode` views and error recovery.
- **`grammars/json`**: stateless lexer with `@loom.CstFold` memoized AST lowering.
- **`grammars/markdown`**: chunked stateful lexer (`@loom.StatefulLexer::chunked`) across line-start, inline, and fenced-code modes, plus a detached source-bound `Document` API.
- **`grammars/moonbit`**: `Lexer::Batch` wrapping an external tokenizer with zero-width ASI tokens.
- **`grammars/css`, `grammars/html`, `grammars/jsx`**: recovery-focused grammars including streaming-prefix truncation recovery in JSX.

## Verification Boundaries

Two repository-wide checks guard these boundaries automatically:

- **Dependency boundaries** (`scripts/check-deps.sh`): ensures lower layers never import upper layers.
- **Incremental parity** (`dowdiness/loom/testing`): `@testing.assert_changes_match_full_parse` verifies that applying a `ChangeSet` incrementally produces the exact same CST and diagnostics as parsing the edited text from scratch.

## Next Steps

- [Parse Pipeline](pipeline.md) — follow a source edit step by step from `ChangeSet` to derived views
- [Seam Two-Tree Model](seam-model.md) — green vs. red trees, `TreeBuilder`, and metadata policies
- [Generic Parser Core](generic-parser.md) — writing a grammar with `Language[T, K]` and `SyntaxContext[T, K]`
- [Choosing a Parser](../api/choosing-a-parser.md) — picking between `parse_once`, `Parser`, and `ReactiveParser`

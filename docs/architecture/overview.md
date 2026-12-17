# Architecture Overview

Most compiler frontends drop whitespace, discard punctuation, and reparse from scratch on every change. Editors need the opposite: lossless source trees, recovery on half-typed input, and incremental updates scoped to the edited region.

Loom splits these responsibilities into independent MoonBit modules with strict one-way dependencies.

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

Dependencies point strictly downward. `dowdiness/seam` has no dependency on lexers or parsers. `dowdiness/loom` knows nothing about any specific language. `dowdiness/diagnostic` and `dowdiness/text_change` stand alone so downstream tools can reuse them without importing the parser engine.

## Layer Responsibilities

### `core/seam` — Lossless CST Storage

`seam` separates offset-free green trees (`@seam.CstNode`, `@seam.CstToken`) from positioned red views (`@seam.SyntaxNode`, `@seam.SyntaxToken`). Because green nodes carry no absolute offsets, an unchanged subtree can be reused directly even when earlier text shifts its position.

### `core/loom` — Generic Incremental Engine

A grammar supplies one `@loom.Language[T, K]` containing a `@loom.Lexer[T]` and a parse function over `@loom.SyntaxContext[T, K]`. Loom provides edit-aware lexing, $O(1)$ subtree reuse, error recovery combinators, and coherent `@loom.ParseSnapshot` values.

### `core/loom/reactive` and `core/loom/projection` — Downstream Caching

`@reactive.ReactiveParser` connects `@loom.Parser` to `dowdiness/incr`. Derived views (`syntax_tree()`, `diagnostics()`, `derive_ast(...)`) skip downstream work when structural `Eq` holds, and `watch_semantic(...)` preserves the last valid semantic model during mid-edit syntax errors.

`dowdiness/loom/projection` aligns `LeafSpan` sequences across `ChangeSet` edits via `IdentityBaseline[Id]` when editors need stable IDs on headings, bindings, or diagram nodes.

### `grammars/` and `examples/` — Reference Consumers

| Package | Highlights |
|---------|------------|
| `grammars/lambda` | Reference recursive-descent grammar with typed `SyntaxNode` views |
| `grammars/json` | `Lexer::Stateless` and `@loom.CstFold` lowering |
| `grammars/markdown` | `StatefulLexer::chunked` across line-start, inline, and fenced-code modes |
| `grammars/moonbit` | `Lexer::Batch` wrapping an external tokenizer with zero-width ASI tokens |
| `grammars/css`, `html`, `jsx` | Recovery-focused grammars, including EOF truncation recovery in JSX |
| `examples/json-settings`, `graph-dsl` | Reactive semantic validation and token-role projections |

## Guardrails

- `scripts/check-deps.sh` enforces the downward dependency graph across all modules.
- `@testing.assert_changes_match_full_parse` verifies that incremental parses produce the exact same CST and diagnostics as fresh parses.

## Next Steps

- [Parse Pipeline](pipeline.md) — trace one edit through all five stages
- [Seam Two-Tree Model](seam-model.md) — green/red tree mechanics and invariants
- [Generic Parser Core](generic-parser.md) — authoring a `Language[T, K]`
- [Choosing a Parser](../api/choosing-a-parser.md) — `parse_once` vs. `Parser` vs. `ReactiveParser`

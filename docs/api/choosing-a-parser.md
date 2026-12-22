# Choosing a Parser

Pick one of Loom's three parser entry points by how your source changes:

- **Parse once and discard** → `Language::parse_once` (`dowdiness/loom`)
- **Edit repeatedly, pull snapshots yourself** → `@loom.Parser` (`dowdiness/loom`)
- **Edit repeatedly, cache downstream analyses** → `@reactive.ReactiveParser` (`dowdiness/loom/reactive`)

All three return the same `@loom.ParseSnapshot`.

## 1. `Language::parse_once`

Best for CLIs, linters, formatters, and batch tools. No session state is kept:

```mbt nocheck
let snap = language.parse_once(source)
// Or attach a file identity for diagnostics:
let snap = language.parse_once(source, source_id=@diagnostic.SourceId("main.src"))
```

## 2. `@loom.Parser`

Best for edit loops, custom schedulers, or language-specific wrappers:

```mbt nocheck
let source_id = @diagnostic.SourceId("editor.src")
let parser = @loom.Parser(initial_source, language, source_id~)

let snap1 = parser.apply_changes(changes)     // incremental; raises SourceMismatch on bad base length
let snap2 = parser.replace_source(new_source) // full reparse under the same source_id
```

Malformed syntax still returns a recovered `ParseSnapshot` with diagnostics. Pair with `@loom.CstFold[Ast]` if you want memoized AST building without a reactive runtime.

## 3. `@reactive.ReactiveParser`

Best for editors and IDEs where downstream work (AST lowering, type checking, outlines) should skip recomputation when structural `Eq` holds:

```mbt nocheck
let source_id = @diagnostic.SourceId("workspace.src")
let parser = @reactive.ReactiveParser(initial_source, language, source_id~)
let ast_cell = parser.derive_ast(fold_cst_node)

parser.apply_changes(changes)
let ast = ast_cell.get()
```

Available derived views on `parser`: `state()`, `source()`, `syntax_tree()`, `diagnostics()`, and `derive_ast(fold)` (requires `Ast : Eq`). Use `parser.snapshot()` for a non-reactive point-in-time `ParseSnapshot`. For a GC-rooted value computed from the `SyntaxNode` and frozen with `detach()`, use `parser.view(compute)` (`@reactive.SyntaxView[T]`). Pass `runtime? : @cells.Runtime` when several parsers share one reactive graph.

## Advanced Details

### Keeping a Last-Good Model (`keep_last_good`)

When semantic validation rejects half-typed input, `parser.keep_last_good(analyze)` returns a `@reactive.LastGood[Model, Reason]`. It keeps the last accepted model alongside live rejection reasons, so previews do not flicker. The parser re-runs `analyze` on every edit, so `state()` is always current:

```mbt nocheck
let settings = parser.keep_last_good(candidate => {
  // candidate.source / candidate.syntax / candidate.diagnostics to judge, candidate.last_accepted (if any), and
  // candidate.edits : Recorded(ordered ChangeSets) or Lost (after
  // replace_source, or more than 256 edits since the last acceptance).
  match validate_model(candidate) {
    Ok(model) => Accept(model)
    Err(reason) => Reject(reason)
  }
})

match settings.state() {
  Accepted(accepted) => use_model(accepted.model)
  Rejected(reason~, last_accepted~, ..) => {
    show_warning(reason)
    if last_accepted is Some(stale) { keep_rendering(stale.model) }
  }
}
```

See [`dowdiness/loom/reactive`: `SyntaxView` and `LastGood`](../../core/loom/reactive/README.mbt.md) for when to choose `view` vs. `keep_last_good`, and [Last-good semantic models](last-good-semantic-attachment.md) for settlement order, edit history, and lifetime.

### Managing `SourceId`

`source_id~` is optional on `parse_once`, `@loom.Parser`, and `@reactive.ReactiveParser` (defaulting to `@diagnostic.SourceId("<input>")`). For multi-file editors or file-backed tools, allocate `@diagnostic.SourceId` at your document boundary and keep it stable across edits and `replace_source` calls on that file. Every `ParseSnapshot` implements `@diagnostic.SourceResolver`, so you can render its diagnostics directly via `snap.diagnostics.render(snap)`.

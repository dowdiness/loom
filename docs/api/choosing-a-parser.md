# Choosing a Parser

Loom offers three ways to run a `@loom.Language[T, K]`. Pick based on two questions: will the source change in place, and do downstream analyses need reactive caching?

| Entry point | Package | Keeps prior tree? | Reactive cells? | Use when |
|-------------|---------|-------------------|-----------------|----------|
| `Language::parse_once` | `dowdiness/loom` | No | No | CLIs, linters, formatters, batch jobs |
| `@loom.Parser` | `dowdiness/loom` | Yes | No | Edit loops, custom schedulers, language wrappers |
| `@reactive.ReactiveParser` | `dowdiness/loom/reactive` | Yes | Yes | Editors, IDEs, multi-stage semantic pipelines |

All three produce the same `@loom.ParseSnapshot`.

## 1. One-Shot (`Language::parse_once`)

Use `parse_once` when you parse a string once and throw the parser away:

```mbt nocheck
let source_id = @diagnostic.SourceId("main.src")
let snap = language.parse_once(source_id, source)
```

No session state is retained.

## 2. Imperative Incremental (`@loom.Parser`)

Use `@loom.Parser` when a document is edited repeatedly and you want direct control over parse timing:

```mbt nocheck
let source_id = @diagnostic.SourceId("editor.src")
let parser = @loom.Parser(source_id, initial_source, language)

let snap1 = parser.apply_changes(changes)     // incremental; raises SourceMismatch on bad base length
let snap2 = parser.replace_source(new_source) // full reparse under the same source_id
let latest = parser.snapshot()
```

Syntax errors still return a recovered `ParseSnapshot` with diagnostics. Pair `@loom.Parser` with `@loom.CstFold[Ast]` if you want memoized AST building without a reactive runtime.

## 3. Reactive Incremental (`@reactive.ReactiveParser`)

In an editor, whitespace edits change the CST even when the lowered AST stays identical. `@reactive.ReactiveParser` wraps `@loom.Parser` in `dowdiness/incr` so downstream queries run lazily and stop early when `Eq` holds:

```mbt nocheck
let source_id = @diagnostic.SourceId("workspace.src")
let parser = @reactive.ReactiveParser(source_id, initial_source, language)
let ast_cell = parser.derive_ast(fold_cst_node)

parser.apply_changes(changes)
let ast = ast_cell.get()
```

Derived views on `parser.runtime()`:

- `snapshot()`, `source()`, `syntax_tree()`, `diagnostics()`
- `derive_ast(fold)` — memoized `@cells.Derived[Ast]` (requires `Ast : Eq`)

Pass `runtime? : @cells.Runtime` when several parsers share one reactive graph. Otherwise, attach downstream cells to `parser.runtime()`.

### Keeping a Last-Good Model (`watch_semantic`)

Syntax recovery always produces a tree, yet semantic validation often fails mid-edit (for example, an incomplete JSON setting). Dropping the previous valid model on every keystroke makes UI previews flicker.

`parser.watch_semantic(analyze)` returns a `@reactive.SemanticWatch[M, R]` that retains the last accepted model alongside live rejection reasons:

```mbt nocheck
let watch = parser.watch_semantic(fn(prev_accepted, snap, changes) {
  match validate_model(prev_accepted, snap, changes) {
    Ok(model) => @reactive.AnalysisDecision::Accept(model)
    Err(reason) => @reactive.AnalysisDecision::Reject(reason)
  }
})

match watch.evaluate() {
  @reactive.AnalysisState::Current(accepted) => use_model(accepted.value)
  @reactive.AnalysisState::Rejected(reason~, last_accepted~, ..) => {
    show_warning(reason)
    if last_accepted is Some(prev) { keep_rendering(prev.value) }
  }
}
```

## `SourceId` Ownership

Allocate `@diagnostic.SourceId` at your document boundary and keep it stable across edits and `replace_source` calls on that file.

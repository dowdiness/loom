# Choosing a Parser

Once a grammar defines a `@loom.Language[T, K]`, Loom exposes three ways to run it. Picking the right one depends on two questions: will the source text be edited in place, and do downstream analyses need reactive caching?

| Entry point | Package | Retains previous tree? | Reactive cells? | Best fit |
|-------------|---------|------------------------|-----------------|----------|
| `Language::parse_once` | `dowdiness/loom` | No | No | CLI tools, linters, formatters, batch builds |
| `@loom.Parser` | `dowdiness/loom` | Yes | No | Edit loops, custom schedulers, language-specific wrappers |
| `@reactive.ReactiveParser` | `dowdiness/loom/reactive` | Yes | Yes (`dowdiness/incr`) | Editors, IDEs, multi-stage semantic pipelines |

All three produce the same `@loom.ParseSnapshot` (`source_id`, `source`, `syntax : @seam.SyntaxNode`, `diagnostics : @loom.DiagnosticSet`, `reuse_count`, `revision`).

## 1. One-Shot Parsing (`Language::parse_once`)

When you parse a file once and discard the parser, keeping a previous tree or reactive runtime only adds overhead. Call `parse_once` directly on the language:

```mbt nocheck
let source_id = @diagnostic.SourceId("main.src")
let snap = language.parse_once(source_id, source)
```

`parse_once` runs the lexer and parser once and returns a detached `ParseSnapshot`. No session state is allocated.

## 2. Imperative Incremental Parsing (`@loom.Parser`)

When a document is edited repeatedly and you want direct control over when parsing runs, use `@loom.Parser`:

```mbt nocheck
let source_id = @diagnostic.SourceId("editor.src")
let parser = @loom.Parser(source_id, initial_source, language)

// Incremental update from a validated ChangeSet
let snap1 = parser.apply_changes(changes)

// Full replacement when no ChangeSet is available
let snap2 = parser.replace_source(new_source)

// Read the latest snapshot without reparsing
let current = parser.snapshot()
```

- `apply_changes(@text_change.ChangeSet)` validates that the change set matches the current source length (raising `@loom.SourceMismatch` without mutating state if it does not), re-lexes the damaged region, reuses untouched `CstNode` subtrees, and returns the new `ParseSnapshot`.
- `replace_source(String)` parses a new string from scratch while keeping the same `source_id` and advancing `revision`.
- Malformed syntax still produces a recovered `ParseSnapshot` with diagnostics rather than throwing an error.

Pair `@loom.Parser` with `@loom.CstFold[Ast]` when you want memoized AST construction without a reactive runtime.

## 3. Reactive Incremental Parsing (`@reactive.ReactiveParser`)

In an interactive editor or IDE, parsing is only the first step. Type checking, symbol tables, outlines, and renderers all depend on the syntax tree. If an edit changes whitespace or a comment, the CST changes, yet the lowered AST may be structurally identical.

`@reactive.ReactiveParser` wraps `@loom.Parser` in a `dowdiness/incr` runtime so downstream computations run lazily and short-circuit on structural equality (`Eq`):

```mbt nocheck
let source_id = @diagnostic.SourceId("workspace.src")
let parser = @reactive.ReactiveParser(source_id, initial_source, language)

let ast_cell = parser.derive_ast(fold_cst_node)

parser.apply_changes(changes)
let snap = parser.current_snapshot()
let ast = ast_cell.get()
```

### Derived Views

`ReactiveParser` exposes five `@cells.Derived` views on `parser.runtime()`:

- `snapshot()` — current `@loom.ParseSnapshot`
- `source()` — current source string
- `syntax_tree()` — current `@seam.SyntaxNode`
- `diagnostics()` — current `@loom.DiagnosticSet`
- `derive_ast(fold)` — memoized `@cells.Derived[Ast]` (requires `Ast : Eq`) that folds `@seam.CstNode` bottom-up and backdates downstream cells when the resulting `Ast` is unchanged

Pass an existing `runtime? : @cells.Runtime` to `ReactiveParser(...)` when multiple parsers or workspace inputs must share one reactive graph. When omitted, `ReactiveParser` creates and owns a fresh runtime; attach downstream derived cells to `parser.runtime()` rather than creating a second runtime.

### Last-Good Semantic Models (`watch_semantic`)

Syntax recovery guarantees a `SyntaxNode` on every keystroke, yet semantic validation often cannot accept half-typed input (for example, a broken JSON configuration file or an unclosed type annotation). Discarding the last valid model on every typo causes UI panels and previews to flicker or go blank.

`parser.watch_semantic(analyze)` returns a `@reactive.SemanticWatch[M, R]` that tracks both the latest parse and the last accepted semantic value:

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
    if last_accepted is Some(prev) {
      keep_rendering(prev.value)
    }
  }
}
```

The callback receives the previous `Accepted[M]?`, the new `@loom.ParseSnapshot`, and the accumulated `@text_change.ChangeSet` since the last evaluation. Returning `Accept(model)` advances the accepted baseline; returning `Reject(reason)` surfaces the failure while preserving `last_accepted` so the caller can keep rendering the last valid state until the edit completes.

## Stable `SourceId` Ownership

All three entry points require a `@diagnostic.SourceId`. Allocate it at your document or workspace boundary and keep it stable across edits and `replace_source` calls on the same document so diagnostics from multiple files stay distinguishable.

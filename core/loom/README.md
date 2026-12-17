# `dowdiness/loom`

Editing a single character near the top of a 5,000-line file shifts the byte offset of every token after it. A conventional parser discards the whole tree and starts from offset zero, throwing away work for thousands of untouched lines.

`dowdiness/loom` avoids that rebuild. A grammar describes its tokens, its syntax kinds, and a recursive-descent parser over `SyntaxContext[T, K]`. Loom handles edit-aware lexing, lossless concrete syntax trees (CSTs), subtree reuse across edits, error recovery, and optional reactive updates.

## Packages

`core/loom/` contains four packages:

| Package | Role |
|---------|------|
| `dowdiness/loom` | `Language[T, K]`, `Lexer[T]`, `SyntaxContext[T, K]`, `Parser`, `ParseSnapshot`, `CstFold[Ast]`, `DiagnosticSet` |
| `dowdiness/loom/reactive` | `ReactiveParser` and `SemanticWatch[M, R]` built on `dowdiness/incr` |
| `dowdiness/loom/projection` | `IdentityBaseline[Id]`, `LeafSpan`, and `StringIdPool` for stable semantic leaf IDs across edits |
| `dowdiness/loom/testing` | `assert_changes_match_full_parse` to verify incremental parses match full reparses |

## Defining a Language

Every grammar plugs into Loom through two traits (`TokenKinds` and `SyntaxKinds`), a `Lexer[T]`, and a parse function `(SyntaxContext[T, K]) -> Unit`.

`TokenKinds` tells Loom which tokens are trivia (whitespace and comments that the parser skips automatically while keeping them in the CST), which token marks end-of-file, and which token represents a lexing error. `SyntaxKinds` supplies the root, error, and optional incomplete node kinds. Both extend `@seam.ToRawKind`, which maps enum variants to compact `RawKind(Int32)` values.

```mbt nocheck
pub impl @loom.TokenKinds for Token with eof() { Eof }
pub impl @loom.TokenKinds for Token with error() { Error }
pub impl @loom.TokenKinds for Token with trivia() { [Whitespace, Comment] }

pub impl @loom.SyntaxKinds for SyntaxKind with root() { SourceFile }
pub impl @loom.SyntaxKinds for SyntaxKind with error() { ErrorNode }
```

### Choosing a Lexer Shape

How much context does a single token need? The answer picks the `Lexer[T]` variant:

- `Lexer::Stateless((StringView) -> LexStep[T])` scans the next token from the remaining slice alone. Use this for languages like JSON or lambda calculus where every token starts cleanly from the current character.
- `Lexer::Stateful(StatefulLexer[T])` threads an explicit lexer mode `M : Eq` across tokens. Use `StatefulLexer(initial_mode~, step~, can_resume?)` for one token per step, or `StatefulLexer::chunked(initial_mode~, step~, can_resume?)` when one step emits several tokens via `LexEmitter[T]` (such as a Markdown line carrying list markers and text). When an edit occurs, Loom re-lexes from the damaged region and stops once the lexer mode converges with the previous stream.
- `Lexer::Batch((@diagnostic.SourceId, String) -> LexResult[T])` wraps an existing whole-file tokenizer when the language already ships its own lexer.

Each `LexStep[T]` yields `Token(tok, len~)`, `Invalid(offset~, len~, message~)`, `Incomplete(expected~)`, or `Done`. All lengths and offsets in Loom are UTF-16 code-unit counts, matching MoonBit's `String` indexing.

### Writing the Grammar with `SyntaxContext[T, K]`

A naive recursive-descent parser writes nodes straight into a tree. How does incremental reuse work if the parser never sees the previous tree?

In Loom, the grammar calls `ctx.node(kind, fn() { ... })`. Before running the closure, `SyntaxContext` checks whether the previous CST has an untouched node of the same `kind` whose leading tokens match the current stream and whose lookahead dependencies remain valid. On a hit, Loom splices the old `@seam.CstNode` straight into the new tree and skips the closure. On a miss, it opens a node, runs the closure, and closes it.

Left-associative constructs like `a + b + c` pose a different problem: when parsing `a`, the parser does not yet know whether a `+` follows. Calling `ctx.node(Expr, ...)` returns a `CompletedMarker`; once `+` appears, `ctx.wrap(marker, BinaryExpr, fn() { ... })` retroactively wraps the already-completed left operand inside `BinaryExpr`.

Common `SyntaxContext[T, K]` operations:

- **Inspecting tokens**: `peek()`, `peek_ahead(n)`, `peek_past(pred)`, `at(tok)`, `at_eof()`, `at_immediately(tok)`, `current_text()`, `current_range()`
- **Consuming tokens**: `bump(kind)`, `eat(tok, as_~)`, `expect(tok, as_~)`, `expect_immediately(tok, as_~)`, `bump_while(pred, as_~)`, `insert_empty(kind)`
- **Structuring nodes**: `node(kind, body)`, `wrap(marker, kind, body)`
- **Speculation**: `lookahead(body)` evaluates a predicate and rolls back; `try_parse(body)` commits on success or rolls back on `raise @loom.Backtrack`
- **Recovery**: `recover(kind, sync_at~, body)` paired with `expect_or_recover(tok, as_~)`, `skip_until(pred)`, `skip_until_balanced(open, close)`, `bump_as_error()`
- **Diagnostics**: `error_at(range, msg, code?)`, `error_at_current(msg, code?)`, `error_expected(expected, code?)`, `report(diag)`
- **Context-sensitive reuse**: `with_reuse_scope(ReuseScope(ctx_value, parent?), body)` keys reuse on inherited grammar state (such as disallowing struct literals in an `if` condition)

Assemble the lexer and parse function into a single `Language[T, K]`:

```mbt nocheck
pub let language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::Stateless(lex_step),
  parse=parse_root,
)
```

## Parsing: One-Shot, Imperative, or Reactive

Once you have a `Language[T, K]`, three entry points match three caller lifetimes:

1. **One-shot (`Language::parse_once`)** parses a single string and returns a `ParseSnapshot` with no retained session state.
2. **Imperative (`@loom.Parser`)** keeps the previous tree and token stream so edits reuse subtrees. Pass an edit batch via `apply_changes(@text_change.ChangeSet)` or reset the entire text with `replace_source(String)`. Both return a fresh `ParseSnapshot`.
3. **Reactive (`@reactive.ReactiveParser`)** wraps the same incremental engine in `dowdiness/incr` cells (`snapshot()`, `source()`, `syntax_tree()`, `diagnostics()`), plus `derive_ast` for memoized AST folds and `watch_semantic` for last-good semantic models.

```mbt nocheck
let source_id = @diagnostic.SourceId("example.src")
let parser = @loom.Parser(source_id, "let x = 1", language)
let snap = parser.snapshot()
// snap.syntax : @seam.SyntaxNode
// snap.diagnostics : @loom.DiagnosticSet
// snap.reuse_count : Int32
// snap.revision : Int32
```

Every `ParseSnapshot` pairs the exact `source`, `syntax : @seam.SyntaxNode`, `diagnostics : DiagnosticSet`, `reuse_count`, and `revision` from one parse. Downstream consumers read from a single snapshot so positions, tree structure, and diagnostics never drift apart.

## Folding CSTs into an AST

Walking a whole `SyntaxNode` tree after every keystroke would undo the savings of incremental parsing. `CstFold[Ast]` memoizes a bottom-up fold keyed by `@seam.CstNode` identity:

```mbt nocheck
let folder = @loom.CstFold(fn(node, recurse) {
  // Pattern-match node.kind(), call recurse(child) for child CstNodes
  ...
})
let ast = folder.fold(snap.syntax.cst_node())
let stats = folder.stats() // FoldStats { reused, recomputed }
```

Because `CstNode` stores no absolute offsets, an unchanged subtree from an earlier revision hashes and compares equal to itself, so `CstFold::fold` returns the cached `Ast` directly.

## Verifying Incremental Parity

Incremental reuse is only sound if applying edits produces the exact same CST and diagnostics as parsing the edited text from scratch. The `dowdiness/loom/testing` package enforces that invariant in one call:

```mbt nocheck
let reused = @testing.assert_changes_match_full_parse(
  source_id,
  initial_source,
  changes,
  language,
)
```

`assert_changes_match_full_parse` runs an incremental `apply_changes`, runs a fresh `parse_once` on the resulting text, asserts identical CST structure and diagnostics, and returns the count of reused nodes.

## Further Reading

- [Architecture Overview](../../docs/architecture/overview.md) — module boundaries and layering
- [Choosing a Parser](../../docs/api/choosing-a-parser.md) — deciding between `parse_once`, `Parser`, and `ReactiveParser`
- [Seam Two-Tree Model](../../docs/architecture/seam-model.md) — why `CstNode` and `SyntaxNode` are separate types
- [Full API Specification](../../docs/api/loom-api-specification.md) — complete Loom 1.0 contract
- [`pkg.generated.mbti`](pkg.generated.mbti) — generated public signatures

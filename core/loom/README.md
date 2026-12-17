# `dowdiness/loom`

Typing one character near the top of a file shifts every offset below it. Most parsers discard the tree and start over. Loom re-lexes the edited span, reuses untouched CST subtrees, and hands back a complete tree with diagnostics.

A grammar plugs in through one `Language[T, K]` value.

## Packages

| Package | Exports |
|---------|---------|
| `dowdiness/loom` | `Language[T, K]`, `Lexer[T]`, `SyntaxContext[T, K]`, `Parser`, `ParseSnapshot`, `CstFold[Ast]`, `DiagnosticSet` |
| `dowdiness/loom/reactive` | `ReactiveParser`, `SemanticWatch[M, R]` (built on `dowdiness/incr`) |
| `dowdiness/loom/projection` | `IdentityBaseline[Id]`, `LeafSpan`, `StringIdPool` |
| `dowdiness/loom/testing` | `assert_changes_match_full_parse` |

## Minimal Example

Every grammar needs two traits (`TokenKinds` and `SyntaxKinds`), a `Lexer[T]`, and a parse function. Here is a tiny addition grammar from end to end:

```mbt nocheck
// 1. Implement @seam.ToRawKind plus Loom's token and syntax traits.
pub impl @loom.TokenKinds for Token with eof() { Eof }
pub impl @loom.TokenKinds for Token with error() { Error }
pub impl @loom.TokenKinds for Token with trivia() { [Whitespace] }

pub impl @loom.SyntaxKinds for SyntaxKind with root() { SourceFile }
pub impl @loom.SyntaxKinds for SyntaxKind with error() { ErrorNode }

// 2. Scan one token from the front of the remaining slice.
fn lex_step(view : StringView) -> @loom.LexStep[Token] {
  match view {
    [' ', ..] => @loom.LexStep::Token(Whitespace, len=1)
    ['+', ..] => @loom.LexStep::Token(Plus, len=1)
    ['0'..='9', ..] => @loom.LexStep::Token(Number, len=scan_digits(view))
    [] => @loom.LexStep::Done
    _ => @loom.LexStep::Invalid(offset=0, len=1, message="unexpected character")
  }
}

// 3. Parse using ctx.node (enables reuse) and ctx.wrap (for left-associativity).
fn parse_expr(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> Unit {
  let mut lhs = ctx.node(NumberExpr, fn() { ctx.expect(Number, as_=NumberToken) })
  while ctx.at(Plus) {
    lhs = ctx.wrap(lhs, AddExpr, fn() {
      ctx.bump(PlusToken)
      let _ = ctx.node(NumberExpr, fn() { ctx.expect(Number, as_=NumberToken) })
    })
  }
}

// 4. Bundle into one Language value.
pub let language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::Stateless(lex_step),
  parse=parse_expr,
)
```

Why does `parse_expr` never touch the previous tree? `ctx.node` checks the prior CST before running its closure. If an untouched `NumberExpr` matches the new token stream, Loom splices the old `@seam.CstNode` straight into the tree and skips the closure.

## Running a Parser

Pick the entry point that matches your caller:

- **One-shot**: `language.parse_once(source_id, source)` parses once and returns a `ParseSnapshot`.
- **Imperative**: `@loom.Parser(source_id, source, language)` keeps the previous tree. Call `apply_changes(@text_change.ChangeSet)` for incremental edits, or `replace_source(String)` for a full reset.
- **Reactive**: `@reactive.ReactiveParser(source_id, source, language)` exposes `dowdiness/incr` derived views (`syntax_tree()`, `diagnostics()`, `derive_ast(...)`) and `watch_semantic(...)`.

```mbt nocheck
let source_id = @diagnostic.SourceId("calc.src")
let parser = @loom.Parser(source_id, "1 + 2 + 3", language)
let snap = parser.apply_changes(changes)
// snap.syntax : @seam.SyntaxNode
// snap.diagnostics : @loom.DiagnosticSet
// snap.reuse_count : Int32
```

Every `ParseSnapshot` pairs one `source`, `syntax`, `diagnostics`, `reuse_count`, and `revision`. Readers stay consistent because they inspect a single snapshot.

## Memoized AST Folding

If you lower the CST into an AST, `CstFold[Ast]` caches results per `@seam.CstNode`:

```mbt nocheck
let folder = @loom.CstFold(fn(node, recurse) { ... })
let ast = folder.fold(snap.syntax.cst_node())
let stats = folder.stats() // FoldStats { reused, recomputed }
```

Unchanged subtrees return their cached `Ast` without re-running the fold.

## Checking Incremental Parity

Incremental reuse must match a full parse byte for byte. `dowdiness/loom/testing` checks both CST structure and diagnostics in one call:

```mbt nocheck
let reused = @testing.assert_changes_match_full_parse(
  source_id,
  initial_source,
  changes,
  language,
)
```

## Guides

- [Architecture Overview](../../docs/architecture/overview.md) — workspace layers and boundaries
- [Generic Parser Core](../../docs/architecture/generic-parser.md) — lexers, recovery, lookahead, and `ReuseScope`
- [Parse Pipeline](../../docs/architecture/pipeline.md) — tracing one edit from `ChangeSet` to `ParseSnapshot`
- [Choosing a Parser](../../docs/api/choosing-a-parser.md) — `parse_once` vs. `Parser` vs. `ReactiveParser`
- [Full API Specification](../../docs/api/loom-api-specification.md) | [`pkg.generated.mbti`](pkg.generated.mbti)

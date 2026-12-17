# `dowdiness/loom`

Loom is an incremental CST parser framework for MoonBit. When source text changes, it re-lexes the edited span, reuses untouched subtrees from the previous parse, and returns a lossless tree with diagnostics.

Every grammar plugs in through one `Language[T, K]` value. You parse it once with `parse_once`, update it across edits with `Parser`, or connect it to reactive cells with `ReactiveParser`.

## Parsing and Editing

Start from an existing `Language[T, K]`:

```mbt nocheck
let source_id = @diagnostic.SourceId("calc.src")
let parser = @loom.Parser(source_id, "1 + 2 + 3", language)

let snap = parser.apply_changes(changes)
// snap.syntax      : @seam.SyntaxNode
// snap.diagnostics : @loom.DiagnosticSet
// snap.reuse_count : Int32
```

Every parse returns a `ParseSnapshot`. Its source string, syntax tree, and diagnostics always come from the same revision. Use `replace_source(new_source)` when you do not have a `@text_change.ChangeSet`, or `language.parse_once(source_id, source)` when you only need a single parse.

## Defining a `Language`

Building your own grammar takes three small pieces.

**1. Kind traits.** Map your token enum `T` and syntax-kind enum `K` to `@seam.ToRawKind`, then tell Loom which tokens are trivia, EOF, or errors:

```mbt nocheck
pub impl @loom.TokenKinds for Token with eof() { Eof }
pub impl @loom.TokenKinds for Token with error() { Error }
pub impl @loom.TokenKinds for Token with trivia() { [Whitespace] }

pub impl @loom.SyntaxKinds for SyntaxKind with root() { SourceFile }
pub impl @loom.SyntaxKinds for SyntaxKind with error() { ErrorNode }
```

**2. Lexer.** Scan one token at a time from the remaining `StringView`:

```mbt nocheck
fn lex_step(view : StringView) -> @loom.LexStep[Token] {
  match view {
    [' ', ..] => @loom.LexStep::Token(Whitespace, len=1)
    ['+', ..] => @loom.LexStep::Token(Plus, len=1)
    ['0'..='9', ..] => @loom.LexStep::Token(Number, len=scan_digits(view))
    [] => @loom.LexStep::Done
    _ => @loom.LexStep::Invalid(offset=0, len=1, message="unexpected character")
  }
}
```

**3. Parse function.** Wrap productions in `ctx.node`. Loom checks the previous CST before running the closure and splices an untouched node straight into the new tree when its tokens still match. For left-associative operators, wrap the previous marker with `ctx.wrap`:

```mbt nocheck
fn parse_expr(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> Unit {
  let mut lhs = ctx.node(NumberExpr, fn() { ctx.expect(Number, as_=NumberToken) })
  while ctx.at(Plus) {
    lhs = ctx.wrap(lhs, AddExpr, fn() {
      ctx.bump(PlusToken)
      let _ = ctx.node(NumberExpr, fn() { ctx.expect(Number, as_=NumberToken) })
    })
  }
}

pub let language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::Stateless(lex_step),
  parse=parse_expr,
)
```

## When You Need More

Add these only as your use case grows:

- **Memoized AST folding (`CstFold[Ast]`)**: lowers `@seam.CstNode` to an AST bottom-up and caches results by green node equality, skipping untouched subtrees.
- **Reactive queries (`dowdiness/loom/reactive`)**: `@reactive.ReactiveParser` wraps `Parser` in `dowdiness/incr` cells (`syntax_tree()`, `diagnostics()`, `derive_ast(...)`) and adds `watch_semantic(...)` to keep a last-good model during syntax errors.
- **Stable leaf IDs (`dowdiness/loom/projection`)**: `IdentityBaseline[Id]` preserves IDs across edits for outlines, headings, or diagram nodes.
- **Incremental parity tests (`dowdiness/loom/testing`)**: `@testing.assert_changes_match_full_parse` checks that an incremental edit matches a full parse in both CST and diagnostics.

## Guides

- [Architecture Overview](../../docs/architecture/overview.md) — how the workspace modules fit together
- [Generic Parser Core](../../docs/architecture/generic-parser.md) — stateful lexers, lookahead, recovery, and `ReuseScope`
- [Parse Pipeline](../../docs/architecture/pipeline.md) — what happens step by step on an edit
- [Choosing a Parser](../../docs/api/choosing-a-parser.md) — `parse_once` vs. `Parser` vs. `ReactiveParser`
- [Full API Specification](../../docs/api/loom-api-specification.md) | [`pkg.generated.mbti`](pkg.generated.mbti)

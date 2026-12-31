# `dowdiness/loom`

Loom is an incremental CST parser framework for MoonBit. When source text changes, it re-lexes the edited span, reuses untouched subtrees from the previous parse, and returns a lossless tree with diagnostics.

Every grammar plugs in through one `Language[T, K]` value. You parse it once with `parse_once`, update it across edits with `Parser`, or connect it to reactive cells with `@loom_reactive.Parser`.

## Parsing and Editing

Start from a `Language[T, K]` (such as `language` defined below):

```mbt check
///|
test "parse and edit" {
  // Left operand is 16 UTF-16 code units (>= default reuse_threshold)
  let src = "1000000000000000 + 2"
  let parser = @loom.Parser(src, language)
  let changes = @text_change.ChangeSet::without_source(
    old_length=src.length(),
    edits=[@text_change.Edit::{ start: 19, end: 20, text: "3", }],
  )
  let snap = parser.apply_changes(changes)
  assert_eq(snap.source, "1000000000000000 + 3")
  assert_eq(snap.diagnostics.is_empty(), true)
  assert_eq(snap.reuse_count > 0, true)
}
```

Every parse returns a `ParseSnapshot`. Its source string, syntax tree, and diagnostics always come from the same revision. Pass `source_id=@diagnostic.SourceId("calc.src")` when associating diagnostics with a file name (defaults to `"<input>"`). `ParseSnapshot` implements `@diagnostic.SourceResolver`, so you can render diagnostics directly with `snap.diagnostics.render(snap)` or iterate them with `for d in snap.diagnostics`. Use `replace_source(new_source)` when you do not have a `@text_change.ChangeSet`, or `language.parse_once(source)` when you only need a single parse.

## Defining a `Language`

Building your own grammar takes three small pieces.

**1. Kind traits.** Implement `TokenKinds` (`Eq + Show`) on your token enum `T`, map your syntax-kind enum `K` to `@seam.ToRawKind` + `SyntaxKinds` (including optional `trivia_kinds()`, defaulting to `[]`, and `error_kinds()`, defaulting to `[Self::error()]`), and provide a total `token_kind : (T) -> K` function:

```mbt check
///|
#derive(Eq)
enum Token {
  Number
  Plus
  Whitespace
  Eof
  Error
}

///|
impl Show for Token with fn output(self, logger) {
  logger.write_string(
    match self {
      Number => "Number"
      Plus => "Plus"
      Whitespace => "Whitespace"
      Eof => "Eof"
      Error => "Error"
    },
  )
}

///|
impl @loom.TokenKinds for Token with fn eof() {
  Eof
}

///|
impl @loom.TokenKinds for Token with fn error() {
  Error
}

///|
enum SyntaxKind {
  SourceFile
  ErrorNode
  NumberExpr
  AddExpr
  NumberToken
  PlusToken
  WhitespaceToken
}

///|
impl @seam.ToRawKind for SyntaxKind with fn to_raw(self) {
  match self {
    SourceFile => @seam.RawKind(0)
    ErrorNode => @seam.RawKind(1)
    NumberExpr => @seam.RawKind(2)
    AddExpr => @seam.RawKind(3)
    NumberToken => @seam.RawKind(4)
    PlusToken => @seam.RawKind(5)
    WhitespaceToken => @seam.RawKind(6)
  }
}

///|
impl @loom.SyntaxKinds for SyntaxKind with fn root() {
  SourceFile
}

///|
impl @loom.SyntaxKinds for SyntaxKind with fn error() {
  ErrorNode
}

///|
impl @loom.SyntaxKinds for SyntaxKind with fn trivia_kinds() {
  [WhitespaceToken]
}

///|
fn token_kind(tok : Token) -> SyntaxKind {
  match tok {
    Number => NumberToken
    Plus => PlusToken
    Whitespace => WhitespaceToken
    Eof | Error => ErrorNode
  }
}
```

**2. Lexer.** Scan one token at a time from `@loom.LexCursor` (which automatically tracks lookahead for incremental re-lexing):

```mbt check
///|
fn lex_step(cur : @loom.LexCursor) -> @loom.LexStep[Token] {
  let c = cur.at(0).to_uint16()
  if c == ' ' {
    return @loom.LexStep::Token(Whitespace, len=1)
  }
  if c == '+' {
    return @loom.LexStep::Token(Plus, len=1)
  }
  if c >= '0' && c <= '9' {
    let len = cur.skip_while(1, ch => ch >= '0' && ch <= '9')
    return @loom.LexStep::Token(Number, len~)
  }
  @loom.LexStep::UnexpectedChar(message="unexpected character")
}
```

**3. Parse function.** Wrap productions in `ctx.node`. Loom checks the previous CST before running the closure and splices an untouched node straight into the new tree when its tokens still match. For left-associative operators, wrap the previous marker with `ctx.wrap`:

```mbt check
///|
fn parse_expr(ctx : @loom.SyntaxContext[Token, SyntaxKind, Unit, Unit]) -> Unit {
  let mut lhs = ctx.node(NumberExpr, () => ctx.expect(Number))
  while ctx.at(Plus) {
    lhs = ctx.wrap(lhs, AddExpr, () => {
      ctx.bump()
      let _ = ctx.node(NumberExpr, () => ctx.expect(Number))
    })
  }
}

///|
let language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::stateless(lex_step),
  token_kind~,
  parse=parse_expr,
)
```

## When You Need More

Add these only as your use case grows:

- **Parser-directed lexing (`ctx.relex`)**: reads what comes next with another lexer where only the parser knows how, as for regular expression literals, `>>` in type arguments, template text, or an embedded language.
- **Memoized AST folding (`CstFold[Ast]`)**: lowers `@seam.CstNode` to an AST bottom-up and caches results by green node equality, skipping untouched subtrees.
- **Reactive queries (`dowdiness/loom_reactive`)**: `@loom_reactive.Parser` wraps `Parser` in `dowdiness/incr` cells (`syntax_tree()`, `diagnostics()`, `derive_ast(...)`) and adds `keep_last_good(...)` to keep a last-good model during syntax errors.
- **Stable leaf IDs (`dowdiness/loom/projection`)**: `IdentityBaseline[Id]` preserves IDs across edits for outlines, headings, or diagram nodes.
- **Incremental parity tests (`dowdiness/loom/testing`)**: `@testing.assert_changes_match_full_parse` checks that an incremental edit matches a full parse in both CST and diagnostics.

## Guides

- [Architecture Overview](../../docs/architecture/overview.md) — how the workspace modules fit together
- [Generic Parser Core](../../docs/guides/writing-a-grammar.md) — stateful lexers, lookahead, recovery, typed state, and `max_depth`
- [Parse Pipeline](../../docs/architecture/pipeline.md) — what happens step by step on an edit
- [Choosing a Parser](../../docs/guides/choosing-a-parser.md) — `parse_once` vs. `Parser` vs. `@loom_reactive.Parser`
- [Full API Specification](../../docs/reference/loom-api-specification.md) | [`pkg.generated.mbti`](pkg.generated.mbti)

///|
fn html_token_kind(tok : @token.Token) -> @syntax.SyntaxKind {
  match tok {
    OpenTag(_) => OpenTagToken
    CloseTag(_) => CloseTagToken
    Eq => EqToken
    StringLit => StringToken
    Text => TextToken
    Comment => CommentToken
    Doctype => DoctypeToken
    RawText => RawTextToken
    CData => CDataToken
    Whitespace => WhitespaceToken
    Error(_) => ErrorToken
    EOF => EofToken
  }
}

///|
/// HTML language definition: wires stateful raw-text lexer and parser together.
pub let html_language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language(
  lexer=Stateful(html_stateful_lexer),
  token_kind=html_token_kind,
  parse=parse_html_root,
  reuse_threshold=0,
  max_errors=50,
  max_depth=512,
)

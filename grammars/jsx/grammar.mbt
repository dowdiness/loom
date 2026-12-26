// JSX language wiring and CST → JsxNode fold.

///|
fn attr_string_content(text : StringView, terminated~ : Bool) -> String {
  let end = if terminated { text.length() - 1 } else { text.length() }
  text[1:end].to_owned()
}

///|
fn expr_span_raw(node : @seam.CstNode) -> String {
  let raw_text = @syntax.SyntaxKind::ExprRawTextToken.to_raw()
  let unterminated = @syntax.SyntaxKind::ExprStringUnterminatedToken.to_raw()
  let buf = StringBuilder()
  for t in node.direct_tokens() {
    if t.kind() == raw_text || t.kind() == unterminated {
      buf.write_stringview(t.text())
    }
  }
  buf.to_string()
}

///|
fn fold_attr(node : @seam.CstNode) -> JsxAttr {
  let name = node
    .token(@syntax.SyntaxKind::AttrNameToken.to_raw())
    .map_or("", t => t.text().to_owned())
  let value = match
    node.token(@syntax.SyntaxKind::AttrStringLitToken.to_raw()) {
    Some(t) =>
      JsxAttrValue::StringLit(attr_string_content(t.text(), terminated=true))
    None =>
      match
        node.token(@syntax.SyntaxKind::AttrStringLitUnterminatedToken.to_raw()) {
        Some(t) =>
          JsxAttrValue::StringLit(
            attr_string_content(t.text(), terminated=false),
          )
        None =>
          match node.child(@syntax.SyntaxKind::ExprSpanNode.to_raw()) {
            Some(expr) => JsxAttrValue::ExprSpan(raw=expr_span_raw(expr))
            None => JsxAttrValue::Bare
          }
      }
  }
  JsxAttr(name~, value~)
}

///|
pub fn jsx_fold_node(
  node : @seam.CstNode,
  recurse : (@seam.CstNode) -> JsxNode,
) -> JsxNode {
  let attr_kind = @syntax.SyntaxKind::AttrNode.to_raw()
  match @syntax.SyntaxKind::from_raw(node.kind()) {
    @syntax.RootNode =>
      JsxNode::Root(
        children=ReadOnlyArray::from_iter(node.children().map(recurse)),
      )
    @syntax.ElementNode => {
      let tag = node
        .token(@syntax.SyntaxKind::TagNameToken.to_raw())
        .map_or("", t => t.text().to_owned())
      let attrs : Array[JsxAttr] = []
      let children : Array[JsxNode] = []
      for child in node.children() {
        if child.kind() == attr_kind {
          attrs.push(fold_attr(child))
        } else {
          children.push(recurse(child))
        }
      }
      JsxNode::Element(
        tag~,
        attrs=ReadOnlyArray::from_array(attrs),
        children=ReadOnlyArray::from_array(children),
      )
    }
    @syntax.FragmentNode =>
      JsxNode::Fragment(
        children=ReadOnlyArray::from_iter(node.children().map(recurse)),
      )
    @syntax.TextLeaf => JsxNode::Text(node.text())
    @syntax.ExprSpanNode => JsxNode::ExprSpan(raw=expr_span_raw(node))
    @syntax.ErrorNode => JsxNode::Error(node.text())
    other => JsxNode::Error("unexpected node kind: " + other.to_string())
  }
}

///|
fn jsx_token_kind(tok : @token.Token) -> @syntax.SyntaxKind {
  match tok {
    OpenTagStart => OpenTagStartToken
    TagName => TagNameToken
    Slash => SlashToken
    TagEnd => TagEndToken
    SelfCloseEnd => SelfCloseEndToken
    AttrName => AttrNameToken
    Eq => EqToken
    AttrStringLit => AttrStringLitToken
    AttrStringLitUnterminated => AttrStringLitUnterminatedToken
    BraceOpen => BraceOpenToken
    BraceClose => BraceCloseToken
    ExprRawText => ExprRawTextToken
    ExprStringUnterminated => ExprStringUnterminatedToken
    Text => TextToken
    FragmentOpen => FragmentOpenToken
    FragmentClose => FragmentCloseToken
    Whitespace => WhitespaceToken
    Error(_) => ErrorToken
    EOF => EofToken
  }
}

///|
pub let jsx_language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language(
  lexer=Stateful(jsx_stateful_lexer),
  token_kind=jsx_token_kind,
  parse=parse_jsx_root,
  reuse_threshold=0,
  max_errors=50,
  max_depth=512,
)

///|
pub fn parse_ast(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (JsxNode, @loom.DiagnosticSet) {
  let snap = jsx_language.parse_once(source, source_id~)
  (@loom.CstFold(jsx_fold_node).fold(snap.syntax.cst_node()), snap.diagnostics)
}

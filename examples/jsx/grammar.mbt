// JSX language wiring and CST → JsxNode fold.

///|
fn attr_string_content(text : String, terminated~ : Bool) -> String {
  let end = if terminated { text.length() - 1 } else { text.length() }
  text[1:end].to_owned()
}

///|
fn expr_span_raw(node : @seam.SyntaxNode) -> String {
  let raw_text = @syntax.SyntaxKind::ExprRawTextToken.to_raw()
  let unterminated = @syntax.SyntaxKind::ExprStringUnterminatedToken.to_raw()
  node
  .tokens()
  .filter(t => t.kind() == raw_text || t.kind() == unterminated)
  .map(t => t.text())
  .join("")
}

///|
fn fold_attr(node : @seam.SyntaxNode) -> JsxAttr {
  let name = node
    .direct_token_of_kind(@syntax.SyntaxKind::AttrNameToken.to_raw())
    .map_or("", t => t.text())
  let value = match
    node.direct_token_of_kind(@syntax.SyntaxKind::AttrStringLitToken.to_raw()) {
    Some(t) =>
      JsxAttrValue::StringLit(attr_string_content(t.text(), terminated=true))
    None =>
      match
        node.direct_token_of_kind(
          @syntax.SyntaxKind::AttrStringLitUnterminatedToken.to_raw(),
        ) {
        Some(t) =>
          JsxAttrValue::StringLit(
            attr_string_content(t.text(), terminated=false),
          )
        None =>
          match
            node.direct_child_of_kind(@syntax.SyntaxKind::ExprSpanNode.to_raw()) {
            Some(expr) => JsxAttrValue::ExprSpan(raw=expr_span_raw(expr))
            None => JsxAttrValue::Bare
          }
      }
  }
  JsxAttr(name~, value~)
}

///|
pub fn jsx_fold_node(
  node : @seam.SyntaxNode,
  recurse : (@seam.SyntaxNode) -> JsxNode,
) -> JsxNode {
  let attr_kind = @syntax.SyntaxKind::AttrNode.to_raw()
  match @syntax.SyntaxKind::from_raw(node.kind()) {
    @syntax.RootNode =>
      JsxNode::Root(
        children=ReadOnlyArray::from_array(node.children().map(recurse)),
      )
    @syntax.ElementNode => {
      let tag = node
        .direct_token_of_kind(@syntax.SyntaxKind::TagNameToken.to_raw())
        .map_or("", t => t.text())
      let attrs = node.direct_children_of_kind(attr_kind).map(fold_attr)
      let children = node
        .children()
        .filter(c => c.kind() != attr_kind)
        .map(recurse)
      JsxNode::Element(
        tag~,
        attrs=ReadOnlyArray::from_array(attrs),
        children=ReadOnlyArray::from_array(children),
      )
    }
    @syntax.FragmentNode =>
      JsxNode::Fragment(
        children=ReadOnlyArray::from_array(node.children().map(recurse)),
      )
    @syntax.TextLeaf => JsxNode::Text(node.text())
    @syntax.ExprSpanNode => JsxNode::ExprSpan(raw=expr_span_raw(node))
    @syntax.ErrorNode => JsxNode::Error(node.text())
    other => JsxNode::Error("unexpected node kind: " + other.to_string())
  }
}

///|
pub fn jsx_fold() -> @loom.CstFold[JsxNode] {
  @loom.CstFold(jsx_fold_node)
}

///|
pub let jsx_language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language(
  lexer=Stateful(jsx_stateful_lexer),
  parse=parse_jsx_root,
  reuse_threshold=0,
  max_errors=50,
)

///|
pub fn parse_ast(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (JsxNode, @loom.DiagnosticSet) {
  let snap = jsx_language.parse_once(source_id, source)
  (jsx_fold().fold(snap.syntax), snap.diagnostics)
}

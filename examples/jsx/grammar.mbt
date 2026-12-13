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
  node
  .tokens()
  .filter(t => t.kind == raw_text || t.kind == unterminated)
  .map(t => t.text().to_owned())
  .join("")
}

///|
fn fold_attr(node : @seam.CstNode) -> JsxAttr {
  let name = node
    .direct_token_of_kind(@syntax.SyntaxKind::AttrNameToken.to_raw())
    .map_or("", t => t.text().to_owned())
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
  node : @seam.CstNode,
  recurse : (@seam.CstNode) -> JsxNode,
) -> JsxNode {
  let attr_kind = @syntax.SyntaxKind::AttrNode.to_raw()
  match @syntax.SyntaxKind::from_raw(node.kind()) {
    @syntax.RootNode => {
      let children = node.child_nodes()
      JsxNode::Root(
        children=ReadOnlyArray::makei(children.length(), i => {
          recurse(children[i])
        }),
      )
    }
    @syntax.ElementNode => {
      let tag = node
        .direct_token_of_kind(@syntax.SyntaxKind::TagNameToken.to_raw())
        .map_or("", t => t.text().to_owned())
      let attr_nodes = node.direct_children_of_kind(attr_kind)
      let attrs = ReadOnlyArray::makei(attr_nodes.length(), i => {
        fold_attr(attr_nodes[i])
      })
      let children = node
        .child_nodes()
        .filter(c => c.kind() != attr_kind)
        .map(recurse)
      JsxNode::Element(
        tag~,
        attrs~,
        children=ReadOnlyArray::from_array(children),
      )
    }
    @syntax.FragmentNode => {
      let children = node.child_nodes()
      JsxNode::Fragment(
        children=ReadOnlyArray::makei(children.length(), i => {
          recurse(children[i])
        }),
      )
    }
    @syntax.TextLeaf => JsxNode::Text(node.text())
    @syntax.ExprSpanNode => JsxNode::ExprSpan(raw=expr_span_raw(node))
    @syntax.ErrorNode => JsxNode::Error(node.text())
    other => JsxNode::Error("unexpected node kind: " + other.to_string())
  }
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
  (@loom.CstFold(jsx_fold_node).fold(snap.syntax.cst_node()), snap.diagnostics)
}

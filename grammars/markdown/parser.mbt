///|
pub fn parse_cst(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (@seam.CstNode, @loom.DiagnosticSet) {
  let snapshot = markdown_language.parse_once(source_id, source)
  (snapshot.syntax.cst_node(), snapshot.diagnostics)
}

///|
pub fn parse_block_ast(
  source_id : @diagnostic.SourceId,
  source : String,
) -> @ast.Block {
  let snapshot = markdown_language.parse_once(source_id, source)
  fold_markdown_syntax_with_source(snapshot.syntax, source)
}

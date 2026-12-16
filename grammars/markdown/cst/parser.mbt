///|
pub fn parse(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (@seam.CstNode, @loom.DiagnosticSet) {
  let snapshot = language.parse_once(source_id, source)
  (snapshot.syntax.cst_node(), snapshot.diagnostics)
}

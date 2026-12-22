///|
pub fn parse(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (@seam.CstNode, @loom.DiagnosticSet) {
  let snapshot = language.parse_once(source, source_id~)
  (snapshot.syntax.cst_node(), snapshot.diagnostics)
}

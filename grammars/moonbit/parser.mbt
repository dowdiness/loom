///|
/// Parse to the placeholder AST and diagnostics.
pub fn parse_moonbit(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (MoonbitParseShell, @loom.DiagnosticSet) {
  let snap = moonbit_language.parse_once(source, source_id~)
  (
    @loom.CstFold(moonbit_fold_node).fold(snap.syntax.cst_node()),
    snap.diagnostics,
  )
}

///|
/// Parse to a CST and diagnostics.
pub fn parse_cst(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (@seam.CstNode, @loom.DiagnosticSet) {
  let snap = moonbit_language.parse_once(source, source_id~)
  (snap.syntax.cst_node(), snap.diagnostics)
}

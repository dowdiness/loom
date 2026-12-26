///|
fn build_json_tree_export_spec() -> @seam.TreeExportSpec {
  try! @seam.TreeExportSpec(
    kinds=SyntaxKind::all_kinds()[:],
    top=RootNode,
    policy=json_language.policy(),
    skip=[WhitespaceToken, EofToken][:],
    brackets=[(LBraceToken, RBraceToken), (LBracketToken, RBracketToken)][:],
  )
}

///|
/// Reusable `TreeExportSpec` for JSON CSTs, mapping every structural
/// `SyntaxKind` to a 1-based Lezer-compatible node ID (skipping whitespace
/// and EOF tokens) with `{}` and `[]` bracket metadata.
pub let json_tree_export_spec : @seam.TreeExportSpec = build_json_tree_export_spec()

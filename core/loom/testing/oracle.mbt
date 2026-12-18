///|
/// Verifies that applying a `ChangeSet` incrementally produces the exact
/// same CST and `DiagnosticSet` as parsing the resulting source from scratch.
#callsite(autofill(loc))
pub fn[T : @loom.TokenKinds, K : @loom.SyntaxKinds] assert_changes_match_full_parse(
  old_source : String,
  changes : @text_change.ChangeSet,
  language : @loom.Language[T, K],
  source_id~ : @diagnostic.SourceId = @diagnostic.SourceId("<test>"),
  label? : String,
  loc~ : SourceLoc,
) -> Int32 raise {
  let parser = @loom.Parser(old_source, language, source_id~)
  let inc = parser.apply_changes(changes)
  let full = language.parse_once(inc.source, source_id~)
  let prefix = match label {
    Some(l) => "[" + l + "] "
    None => ""
  }
  if inc.syntax != full.syntax {
    fail(
      prefix + "incremental CST diverged from full parse at " + loc.to_string(),
    )
  }
  if inc.diagnostics != full.diagnostics {
    fail(
      prefix +
      "incremental diagnostics diverged from full parse at " +
      loc.to_string(),
    )
  }
  inc.reuse_count
}

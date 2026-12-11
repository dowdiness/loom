///|
/// Verifies that applying a `ChangeSet` incrementally produces the exact
/// same CST and `DiagnosticSet` as parsing the resulting source from scratch.
#callsite(autofill(loc))
pub fn[T : @loom.TokenKinds, K : @loom.SyntaxKinds] assert_changes_match_full_parse(
  source_id : @diagnostic.SourceId,
  old_source : String,
  changes : @text_change.ChangeSet,
  language : @loom.Language[T, K],
  label? : String,
  loc~ : SourceLoc,
) -> Int32 raise {
  let parser = @loom.Parser(source_id, old_source, language)
  let inc = parser.apply_changes(changes)
  let full = language.parse_once(source_id, inc.source)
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

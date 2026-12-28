///|
/// Whether `offset` falls between the halves of a valid surrogate pair.
/// Lone surrogates never count.
fn splits_surrogate_pair(source : String, offset : Int32) -> Bool {
  offset > 0 &&
  offset < source.length() &&
  source[offset].is_trailing_surrogate() &&
  source[offset - 1].is_leading_surrogate()
}

///|
/// Verifies a snapshot against its own source: the tree text is the source, and
/// no token boundary or diagnostic range splits a surrogate pair.
///
/// Comparing an incremental parse with a full parse cannot find these defects,
/// because both can carry the same one.
#callsite(autofill(loc))
pub fn assert_snapshot_covers_source(
  snapshot : @loom.ParseSnapshot,
  label? : String,
  loc~ : SourceLoc,
) -> Unit raise {
  let prefix = match label {
    Some(l) => "[" + l + "] "
    None => ""
  }
  let source = snapshot.source
  if snapshot.syntax.text() != source {
    fail(
      "\{prefix}tree text differs from the source: \{source.escape()} at \{loc}",
    )
  }
  let mut offset = 0
  for token in snapshot.syntax.tokens() {
    offset += token.text().length()
    if splits_surrogate_pair(source, offset) {
      fail(
        "\{prefix}token boundary \{offset} splits a surrogate pair: \{source.escape()} at \{loc}",
      )
    }
  }
  if offset != source.length() {
    fail(
      "\{prefix}tokens cover \{offset} of \{source.length()} units: \{source.escape()} at \{loc}",
    )
  }
  for diagnostic in snapshot.diagnostics.items() {
    for item in diagnostic.labels {
      if item.span.source_id != snapshot.source_id {
        continue
      }
      let range = item.span.range
      for edge in [range.start.value, range.end.value] {
        if splits_surrogate_pair(source, edge) {
          fail(
            "\{prefix}diagnostic edge \{edge} splits a surrogate pair: \{source.escape()} at \{loc}",
          )
        }
      }
    }
  }
}

///|
/// Verifies that applying a `ChangeSet` incrementally produces the exact
/// same CST and `DiagnosticSet` as parsing the resulting source from scratch.
#callsite(autofill(loc))
pub fn[T, K] assert_changes_match_full_parse(
  old_source : String,
  changes : @text_change.ChangeSet,
  language : @loom.Language[T, K],
  source_id~ : @diagnostic.SourceId = @loom.default_source_id,
  label? : String,
  loc~ : SourceLoc,
) -> Int32 raise {
  let parser = @loom.Parser(old_source, language, source_id~)
  let inc = parser.apply_changes(changes)
  let full = language.parse_once(inc.source, source_id~)
  assert_snapshot_covers_source(full, label?, loc~)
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

///|
/// Verifies that both `Parser::apply_changes` and `Parser::draft_changes` +
/// `commit` produce the exact same CST and `DiagnosticSet` as `parse_once`.
#callsite(autofill(loc))
pub fn[T, K] assert_draft_and_apply_match_full_parse(
  old_source : String,
  changes : @text_change.ChangeSet,
  language : @loom.Language[T, K],
  source_id~ : @diagnostic.SourceId = @loom.default_source_id,
  label? : String,
  loc~ : SourceLoc,
) -> Unit raise {
  ignore(
    assert_changes_match_full_parse(
      old_source,
      changes,
      language,
      source_id~,
      label?,
      loc~,
    ),
  )
  let draft_parser = @loom.Parser(old_source, language, source_id~)
  let draft = draft_parser.draft_changes(changes)
  let full = language.parse_once(draft.source, source_id~)
  let prefix = match label {
    Some(l) => "[" + l + "] "
    None => ""
  }
  if draft.syntax != full.syntax {
    fail(prefix + "draft CST diverged from full parse at " + loc.to_string())
  }
  if draft.diagnostics != full.diagnostics {
    fail(
      prefix +
      "draft diagnostics diverged from full parse at " +
      loc.to_string(),
    )
  }
  let committed = draft.commit()
  if committed.syntax != full.syntax ||
    committed.diagnostics != full.diagnostics {
    fail(
      prefix + "committed draft diverged from full parse at " + loc.to_string(),
    )
  }
}

///|
let default_suffix_probes : ReadOnlyArray[String] = [
  "", "a", "e", "0", "2", "+", "-", ".", " ", "\n", "\"", "\\", "x", "true",
]

///|
/// Differential suffix-invariance contract oracle for stateless `LexCursor`
/// step lexers.
///
/// Runs `step` on `source`, records `max_read = cursor.max_read()`, and
/// verifies that mutating everything at or after `max_read` (when `max_read <=
/// source.length()`, i.e. EOF was not observed) never changes the emitted
/// `LexStep`. Catches hidden mutable state or untracked lookahead regressions.
#callsite(autofill(loc))
pub fn[T : Eq] assert_stateless_lookahead_sound(
  step : (@loom.LexCursor) -> @loom.LexStep[T],
  source : String,
  probes? : ReadOnlyArray[String],
  label? : String,
  loc~ : SourceLoc,
) -> Int32 raise {
  let cursor = @loom.LexCursor(source)
  let expected = step(cursor)
  let max_read = cursor.max_read()
  if max_read > source.length() {
    // EOF was observed inside `source`; suffix mutations past EOF are valid
    // lookahead dependencies and will be invalidated on edits at EOF.
    return max_read
  }
  // `max_read` may fall inside a surrogate pair, where slicing would round.
  let prefix_text = source.unsafe_view(start=0, end=max_read).to_owned()
  let suffix_probes = probes.unwrap_or(default_suffix_probes)
  let tag = match label {
    Some(l) => "[" + l + "] "
    None => ""
  }
  for suffix in suffix_probes {
    let mutated = prefix_text + suffix
    let probe_cursor = @loom.LexCursor(mutated)
    let actual = step(probe_cursor)
    if actual != expected {
      fail(
        tag +
        "stateless lexer depended on suffix past max_read=" +
        max_read.to_string() +
        " (source=" +
        source +
        ", mutated=" +
        mutated +
        ") at " +
        loc.to_string(),
      )
    }
  }
  max_read
}

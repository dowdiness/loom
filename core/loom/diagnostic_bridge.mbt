///|
/// Errors raised when bridging `@diagnostic.DiagnosticFix` values to
/// `@text_change.ChangeSet`.
#derive(Eq, @debug.Debug)
pub(all) suberror DiagnosticBridgeError {
  FixSourceMismatch(
    expected~ : @diagnostic.SourceId,
    actual~ : @diagnostic.SourceId,
  )
  InvalidChange(@text_change.ChangeError)
}

///|
/// Convert a `DiagnosticFix` targeting `source_id` and `source` into a
/// normalized `@text_change.ChangeSet` ready for `Parser::preview_changes` or
/// `Parser::apply_changes`.
///
/// Ordering, overlap, bounds, and UTF-16 boundary validation are delegated to
/// `@text_change.ChangeSet`.
pub fn fix_to_change_set(
  fix : @diagnostic.DiagnosticFix,
  source_id : @diagnostic.SourceId,
  source : StringView,
) -> @text_change.ChangeSet raise DiagnosticBridgeError {
  guard fix.source_id == source_id else {
    raise FixSourceMismatch(expected=fix.source_id, actual=source_id)
  }
  let edits : Array[@text_change.Edit] = Array(capacity=fix.edits.length())
  for edit in fix.edits {
    edits.push({
      start: edit.range.start.value,
      end: edit.range.end.value,
      text: edit.replacement,
    })
  }
  @text_change.ChangeSet(source~, edits=edits[:]) catch {
    err => raise InvalidChange(err)
  }
}

///|
/// Project a `TextRange` through a (possibly multi-hunk) `ChangeSet`.
///
/// Delegates coordinate mapping and boundary bias handling to
/// `ChangeSet::project_range`.
pub fn project_text_range(
  range : @diagnostic.TextRange,
  changes : @text_change.ChangeSet,
  start_bias? : @text_change.Bias,
  end_bias? : @text_change.Bias,
) -> @diagnostic.TextRange raise @text_change.ChangeError {
  let (start, end) = changes.project_range(
    range.start.value,
    range.end.value,
    start_bias?,
    end_bias?,
  )
  @diagnostic.TextRange::from_offsets(start, end) catch {
    _ => abort("internal invariant violated: projected range is invalid")
  }
}

///|
/// Project a `SourceSpan` through a `ChangeSet` applied to `source_id`.
///
/// Spans belonging to other sources are returned unchanged.
pub fn project_source_span(
  span : @diagnostic.SourceSpan,
  source_id : @diagnostic.SourceId,
  changes : @text_change.ChangeSet,
  start_bias? : @text_change.Bias,
  end_bias? : @text_change.Bias,
) -> @diagnostic.SourceSpan raise @text_change.ChangeError {
  if changes.is_empty() || span.source_id != source_id {
    return span
  }
  let range = project_text_range(span.range, changes, start_bias?, end_bias?)
  @diagnostic.SourceSpan(span.source_id, range)
}

///|
/// Project a `Diagnostic`'s label spans through a `ChangeSet` applied to
/// `source_id`.
///
/// Labels belonging to other sources are returned unchanged. Attached `fixes`
/// are left unchanged, matching `Diagnostic::shift`, because fix edits refer
/// to the pre-edit source.
pub fn project_diagnostic(
  diag : @diagnostic.Diagnostic,
  source_id : @diagnostic.SourceId,
  changes : @text_change.ChangeSet,
  start_bias? : @text_change.Bias,
  end_bias? : @text_change.Bias,
) -> @diagnostic.Diagnostic raise @text_change.ChangeError {
  if changes.is_empty() || diag.labels.is_empty() {
    return diag
  }
  let labels : Array[@diagnostic.DiagnosticLabel] = Array(
    capacity=diag.labels.length(),
  )
  for label in diag.labels {
    let span = project_source_span(
      label.span,
      source_id,
      changes,
      start_bias?,
      end_bias?,
    )
    labels.push(
      @diagnostic.DiagnosticLabel(label.style, span, message?=label.message),
    )
  }
  @diagnostic.Diagnostic(
    origin=diag.origin,
    severity=diag.severity,
    message=diag.message,
    code?=diag.code,
    labels=labels[:],
    notes=diag.notes[:],
    fixes=diag.fixes[:],
  )
}

///|
/// Project every diagnostic's label spans in this set through a `ChangeSet`
/// applied to `source_id`.
pub fn DiagnosticSet::project(
  self : DiagnosticSet,
  source_id : @diagnostic.SourceId,
  changes : @text_change.ChangeSet,
  start_bias? : @text_change.Bias,
  end_bias? : @text_change.Bias,
) -> DiagnosticSet raise @text_change.ChangeError {
  if changes.is_empty() || self.items.is_empty() {
    return self
  }
  let items : Array[@diagnostic.Diagnostic] = Array(
    capacity=self.items.length(),
  )
  for diag in self.items {
    items.push(
      project_diagnostic(diag, source_id, changes, start_bias?, end_bias?),
    )
  }
  DiagnosticSet::from_array(items)
}

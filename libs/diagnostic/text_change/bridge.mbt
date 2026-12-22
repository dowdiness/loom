///|
/// Errors raised when converting a `@diagnostic.DiagnosticFix` into a
/// `@text_change.ChangeSet`.
#derive(Eq, @debug.Debug)
pub(all) suberror FixConversionError {
  WrongSource(expected~ : @diagnostic.SourceId, actual~ : @diagnostic.SourceId)
  InvalidEdit(@text_change.ChangeError)
}

///|
/// Convert a `DiagnosticFix` targeting `source_id` and `source` into a
/// normalized `@text_change.ChangeSet`.
///
/// Ordering, overlap, bounds, and UTF-16 boundary validation are delegated to
/// `@text_change.ChangeSet`.
pub fn to_change_set(
  fix : @diagnostic.DiagnosticFix,
  source_id~ : @diagnostic.SourceId,
  source~ : StringView,
) -> @text_change.ChangeSet raise FixConversionError {
  guard fix.source_id == source_id else {
    raise WrongSource(expected=fix.source_id, actual=source_id)
  }
  let edits : Array[@text_change.Edit] = fix.edits
    .iter()
    .map(edit => {
      (
        {
          start: edit.range.start.value,
          end: edit.range.end.value,
          text: edit.replacement,
        } : @text_change.Edit)
    })
    .collect()
  @text_change.ChangeSet(source~, edits=edits[:]) catch {
    err => raise InvalidEdit(err)
  }
}

///|
/// Project a `TextRange` through a (possibly multi-hunk) `ChangeSet`.
///
/// Delegates coordinate mapping and boundary bias handling to
/// `ChangeSet::project_range`.
pub fn project_range(
  range : @diagnostic.TextRange,
  through~ : @text_change.ChangeSet,
  start_bias? : @text_change.Bias,
  end_bias? : @text_change.Bias,
) -> @diagnostic.TextRange raise @text_change.ChangeError {
  let (start, end) = through.project_range(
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
pub fn project_span(
  span : @diagnostic.SourceSpan,
  source_id~ : @diagnostic.SourceId,
  through~ : @text_change.ChangeSet,
  start_bias? : @text_change.Bias,
  end_bias? : @text_change.Bias,
) -> @diagnostic.SourceSpan raise @text_change.ChangeError {
  if span.source_id != source_id {
    return span
  }
  let range = project_range(span.range, through~, start_bias?, end_bias?)
  @diagnostic.SourceSpan(span.source_id, range)
}

///|
/// Remap a `Diagnostic`'s label spans through a `ChangeSet` applied to
/// `source_id`.
///
/// Labels belonging to other sources are returned unchanged. Attached `fixes`
/// targeting `source_id` are dropped on nonempty changes because their edits refer to the pre-edit
/// source and cannot safely be applied after remapping.
pub fn remap_labels(
  diag : @diagnostic.Diagnostic,
  source_id~ : @diagnostic.SourceId,
  through~ : @text_change.ChangeSet,
  start_bias? : @text_change.Bias,
  end_bias? : @text_change.Bias,
) -> @diagnostic.Diagnostic raise @text_change.ChangeError {
  if through.is_empty() {
    for label in diag.labels {
      if label.span.source_id == source_id {
        ignore(
          project_range(label.span.range, through~, start_bias?, end_bias?),
        )
      }
    }
    return diag
  }
  let labels : Array[@diagnostic.DiagnosticLabel] = []
  for label in diag.labels {
    let span = project_span(
      label.span,
      source_id~,
      through~,
      start_bias?,
      end_bias?,
    )
    labels.push(
      @diagnostic.DiagnosticLabel(label.style, span, message?=label.message),
    )
  }
  let fixes : Array[@diagnostic.DiagnosticFix] = diag.fixes
    .iter()
    .filter(fix => fix.source_id != source_id)
    .collect()
  @diagnostic.Diagnostic(
    origin=diag.origin,
    severity=diag.severity,
    message=diag.message,
    code?=diag.code,
    labels=labels[:],
    notes=diag.notes[:],
    fixes=fixes[:],
  )
}

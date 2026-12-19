///|
/// Confidence attached to one neutral diagnostic fix candidate.
#derive(Eq, Debug)
pub(all) enum FixApplicability {
  Always
  MaybeIncorrect
}

///|
/// One half-open UTF-16 text replacement within a `DiagnosticFix`'s target source.
#derive(Eq, Debug)
pub(all) struct TextReplacement {
  range : TextRange
  replacement : String
}

///|
pub fn TextReplacement::TextReplacement(
  range : TextRange,
  replacement : String,
) -> TextReplacement {
  { range, replacement, }
}

///|
/// Expected failures while constructing or applying a diagnostic fix.
#derive(Eq, Debug)
pub(all) suberror DiagnosticFixError {
  EmptyDiagnosticFix
  OverlappingDiagnosticFixEdits(TextRange, TextRange)
  DuplicateDiagnosticFixInsertion(TextRange, TextRange)
  DiagnosticFixSourceMismatch(SourceId, SourceId)
  DiagnosticFixRangeOutOfBounds(TextRange, Int32)
  DiagnosticFixInvalidUtf16Boundary(TextRange)
}

///|
/// One named, atomic, single-source diagnostic fix candidate.
#derive(Eq, Debug)
pub struct DiagnosticFix {
  source_id : SourceId
  title : String
  applicability : FixApplicability
  edits : ReadOnlyArray[TextReplacement]
}

///|
pub fn DiagnosticFix::DiagnosticFix(
  source_id : SourceId,
  title~ : String,
  applicability~ : FixApplicability = MaybeIncorrect,
  edits~ : ArrayView[TextReplacement],
) -> DiagnosticFix raise DiagnosticFixError {
  guard !edits.is_empty() else { raise EmptyDiagnosticFix }
  let normalized = edits.to_owned()
  normalized.sort_by((left, right) => {
    match left.range.start.value.compare(right.range.start.value) {
      0 => left.range.end.value.compare(right.range.end.value)
      order => order
    }
  })
  normalized
  .windows(2)
  .each(window => {
    let previous = window[0].range
    let current = window[1].range
    if previous.start == current.start {
      if previous.start == previous.end && current.start == current.end {
        raise DuplicateDiagnosticFixInsertion(previous, current)
      }
      raise OverlappingDiagnosticFixEdits(previous, current)
    }
    if current.start.value < previous.end.value {
      raise OverlappingDiagnosticFixEdits(previous, current)
    }
  })
  {
    source_id,
    title,
    applicability,
    edits: ReadOnlyArray::from_array(normalized),
  }
}

///|
/// Apply this candidate atomically to the identified in-memory source.
pub fn DiagnosticFix::apply(
  self : DiagnosticFix,
  source_id : SourceId,
  source : String,
) -> String raise DiagnosticFixError {
  guard source_id == self.source_id else {
    raise DiagnosticFixSourceMismatch(self.source_id, source_id)
  }
  let source_length = source.length()
  self.edits.each(edit => {
    let range = edit.range
    guard range.end.value <= source_length else {
      raise DiagnosticFixRangeOutOfBounds(range, source_length)
    }
    guard source.get_view(start=range.start.value, end=range.end.value)
      is Some(_) else {
      raise DiagnosticFixInvalidUtf16Boundary(range)
    }
  })
  let builder = StringBuilder(capacity=source_length)
  for edit in self.edits; cursor = 0 {
    let range = edit.range
    builder.write_stringview(source[cursor:range.start.value])
    builder.write_string(edit.replacement)
    continue range.end.value
  } nobreak {
    builder.write_stringview(source[cursor:])
  }
  builder.to_string()
}

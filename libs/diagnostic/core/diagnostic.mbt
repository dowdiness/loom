///|
/// Type-safe UTF-16 code-unit offset into a source string.
#valtype
#derive(Eq, Debug, Hash, Compare)
pub struct TextOffset {
  value : Int32
}

///|
#derive(Eq, Debug)
pub(all) suberror DiagnosticBuildError {
  NegativeTextOffset(Int32)
  InvalidTextRange(Int32, Int32)
  TextOffsetOverflow(Int32, Int32)
}

///|
pub fn TextOffset::TextOffset(
  value : Int32,
) -> TextOffset raise DiagnosticBuildError {
  guard value >= 0 else { raise NegativeTextOffset(value) }
  { value, }
}

///|
pub fn TextOffset::shift(
  self : TextOffset,
  delta : Int32,
) -> TextOffset raise DiagnosticBuildError {
  let shifted = self.value.to_int64() + delta.to_int64()
  guard shifted <= 2147483647L else {
    raise TextOffsetOverflow(self.value, delta)
  }
  TextOffset(shifted.to_int())
}

///|
fn TextOffset::shift_if_at_or_after(
  self : TextOffset,
  delta : Int32,
  after : TextOffset?,
) -> TextOffset raise DiagnosticBuildError {
  match after {
    Some(boundary) if self.value < boundary.value => self
    _ => self.shift(delta)
  }
}

///|
/// Half-open UTF-16 code-unit source range `[start, end)`.
#valtype
#derive(Eq, Debug, Hash, Compare)
pub struct TextRange {
  start : TextOffset
  end : TextOffset
}

///|
pub fn TextRange::TextRange(
  start : TextOffset,
  end : TextOffset,
) -> TextRange raise DiagnosticBuildError {
  guard end.value >= start.value else {
    raise InvalidTextRange(start.value, end.value)
  }
  { start, end, }
}

///|
pub fn TextRange::from_offsets(
  start : Int32,
  end : Int32,
) -> TextRange raise DiagnosticBuildError {
  TextRange(TextOffset(start), TextOffset(end))
}

///|
/// Zero-width half-open range at an already-validated text offset (e.g. an
/// insertion point).
pub fn TextRange::at(offset : TextOffset) -> TextRange {
  { start: offset, end: offset, }
}

///|
pub fn TextRange::length(self : TextRange) -> Int32 {
  self.end.value - self.start.value
}

///|
pub fn TextRange::shift(
  self : TextRange,
  delta : Int32,
  after? : TextOffset,
) -> TextRange raise DiagnosticBuildError {
  if delta == 0 {
    return self
  }
  TextRange(
    self.start.shift_if_at_or_after(delta, after),
    self.end.shift_if_at_or_after(delta, after),
  )
}

///|
fn format_line_col(pos : LineCol) -> String {
  pos.line.to_string() + ":" + pos.column.to_string()
}

///|
#derive(Eq, Debug)
pub(all) enum DiagnosticSeverity {
  Error
  Warning
  Info
  Hint
}

///|
/// Identifies the subsystem or domain that produced a diagnostic.
#derive(Eq, Debug, Hash)
pub(all) struct DiagnosticOrigin(String)

///|
#derive(Eq, Debug, Hash)
pub(all) struct DiagnosticCode(String)

///|
/// Stable identity of source text within a resolver snapshot.
#derive(Eq, Debug, Hash)
pub(all) struct SourceId(String)

///|
/// Source-qualified half-open UTF-16 code-unit range.
#derive(Eq, Debug, Hash)
pub struct SourceSpan {
  source_id : SourceId
  range : TextRange
}

///|
pub fn SourceSpan::SourceSpan(
  source_id : SourceId,
  range : TextRange,
) -> SourceSpan {
  { source_id, range, }
}

///|
fn SourceSpan::shift(
  self : SourceSpan,
  edited_source : SourceId,
  delta : Int32,
  after? : TextOffset,
) -> SourceSpan raise DiagnosticBuildError {
  if self.source_id != edited_source || delta == 0 {
    self
  } else {
    SourceSpan(self.source_id, self.range.shift(delta, after?))
  }
}

///|
#derive(Eq, Debug, Hash)
pub(all) enum LabelStyle {
  Primary
  Secondary
}

///|
#derive(Eq, Debug)
pub struct DiagnosticLabel {
  style : LabelStyle
  span : SourceSpan
  message : String?
}

///|
pub fn DiagnosticLabel::DiagnosticLabel(
  style : LabelStyle,
  span : SourceSpan,
  message? : String,
) -> DiagnosticLabel {
  { style, span, message, }
}

///|
fn DiagnosticLabel::shift(
  self : DiagnosticLabel,
  edited_source : SourceId,
  delta : Int32,
  after? : TextOffset,
) -> DiagnosticLabel raise DiagnosticBuildError {
  DiagnosticLabel(
    self.style,
    self.span.shift(edited_source, delta, after?),
    message?=self.message,
  )
}

///|
/// Canonical structured diagnostic value for tools and applications.
#derive(Eq, Debug)
pub struct Diagnostic {
  origin : DiagnosticOrigin
  severity : DiagnosticSeverity
  code : DiagnosticCode?
  message : String
  labels : ReadOnlyArray[DiagnosticLabel]
  notes : ReadOnlyArray[String]
  fixes : ReadOnlyArray[DiagnosticFix]
}

///|
pub fn Diagnostic::Diagnostic(
  origin~ : DiagnosticOrigin,
  severity~ : DiagnosticSeverity,
  message~ : String,
  code? : DiagnosticCode,
  labels~ : ArrayView[DiagnosticLabel] = [],
  notes~ : ArrayView[String] = [],
  fixes~ : ArrayView[DiagnosticFix] = [],
) -> Diagnostic {
  {
    origin,
    severity,
    code,
    message,
    labels: ReadOnlyArray::makei(labels.length(), i => labels[i]),
    notes: ReadOnlyArray::makei(notes.length(), i => notes[i]),
    fixes: ReadOnlyArray::makei(fixes.length(), i => fixes[i]),
  }
}

///|
fn Diagnostic::single_primary_span(self : Diagnostic) -> SourceSpan? {
  let mut found : SourceSpan? = None
  for label in self.labels {
    if label.style == LabelStyle::Primary {
      match found {
        None => found = Some(label.span)
        Some(_) => return None
      }
    }
  }
  found
}

///|
pub fn Diagnostic::line_range(
  self : Diagnostic,
  index : LineIndex,
) -> LineRange? {
  match self.single_primary_span() {
    Some(span) =>
      Some(index.line_range(span.range.start.value, span.range.end.value))
    None => None
  }
}

///|
pub fn Diagnostic::format(self : Diagnostic, line_index? : LineIndex) -> String {
  match line_index {
    Some(index) =>
      match self.line_range(index) {
        Some(range) =>
          self.message +
          " [" +
          format_line_col(range.start) +
          "," +
          format_line_col(range.end) +
          "]"
        None => self.message
      }
    None =>
      match self.single_primary_span() {
        Some(span) =>
          self.message +
          " [" +
          span.range.start.value.to_string() +
          "," +
          span.range.end.value.to_string() +
          "]"
        None => self.message
      }
  }
}

///|
pub fn Diagnostic::shift(
  self : Diagnostic,
  edited_source : SourceId,
  delta : Int32,
  after? : TextOffset,
) -> Diagnostic raise DiagnosticBuildError {
  if delta == 0 || self.labels.is_empty() {
    return self
  }
  let labels : Array[DiagnosticLabel] = Array(capacity=self.labels.length())
  for label in self.labels {
    labels.push(label.shift(edited_source, delta, after?))
  }
  { ..self, labels: ReadOnlyArray::from_array(labels), }
}

///|
/// Converts an application-defined value into the canonical diagnostic model.
pub(open) trait ToDiagnostic {
  fn to_diagnostic(Self) -> Diagnostic
}

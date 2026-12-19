///|
/// Immutable collection of diagnostics produced by lexing and parsing.
#derive(Eq, @debug.Debug)
struct DiagnosticSet {
  items : ReadOnlyArray[@diagnostic.Diagnostic]
}

///|
pub fn DiagnosticSet::DiagnosticSet(
  items : ArrayView[@diagnostic.Diagnostic],
) -> DiagnosticSet {
  { items: ReadOnlyArray::from_iter(items.iter()), }
}

///|
pub fn DiagnosticSet::empty() -> DiagnosticSet {
  { items: [], }
}

///|
fn DiagnosticSet::from_array(
  items : Array[@diagnostic.Diagnostic],
) -> DiagnosticSet {
  { items: ReadOnlyArray::from_array(items), }
}

///|
pub fn DiagnosticSet::is_empty(self : DiagnosticSet) -> Bool {
  self.items.is_empty()
}

///|
pub fn DiagnosticSet::length(self : DiagnosticSet) -> Int32 {
  self.items.length()
}

///|
pub fn DiagnosticSet::items(
  self : DiagnosticSet,
) -> ReadOnlyArray[@diagnostic.Diagnostic] {
  self.items
}

///|
pub fn DiagnosticSet::iter(
  self : DiagnosticSet,
) -> Iter[@diagnostic.Diagnostic] {
  self.items.iter()
}

///|
pub fn DiagnosticSet::format(self : DiagnosticSet) -> Array[String] {
  let out : Array[String] = []
  for diag in self.items {
    out.push(diag.format())
  }
  out
}

///|
pub fn DiagnosticSet::format_with_line_col(
  self : DiagnosticSet,
  index : @diagnostic.LineIndex,
) -> Array[String] {
  let out : Array[String] = []
  for diag in self.items {
    out.push(diag.format_with_line_col(index))
  }
  out
}

///|
pub fn[R : @diagnostic.SourceResolver] DiagnosticSet::render_plain(
  self : DiagnosticSet,
  resolver : R,
) -> String raise @diagnostic.DiagnosticRenderError {
  @diagnostic.render_diagnostics_plain(self.items[:], resolver)
}

///|
fn make_diagnostic(
  source_id : @diagnostic.SourceId,
  origin : String,
  start : Int32,
  end : Int32,
  message : String,
  code? : @diagnostic.DiagnosticCode,
) -> @diagnostic.Diagnostic {
  let range = @diagnostic.TextRange::from_offsets(start, end) catch {
    _ => abort("internal invariant violated: invalid diagnostic range")
  }
  let span = @diagnostic.SourceSpan(source_id, range)
  let label = @diagnostic.DiagnosticLabel(Primary, span, Some(message))
  @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin(origin),
    severity=Error,
    message~,
    code~,
    labels=[label],
  )
}

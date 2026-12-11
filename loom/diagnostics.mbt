/// Immutable collection of diagnostics produced by lexing and parsing.
#derive(Eq, @debug.Debug)
pub struct DiagnosticSet {
  priv items : ReadOnlyArray[@diagnostic.Diagnostic]
}

///|
pub fn DiagnosticSet::DiagnosticSet(
  items : ArrayView[@diagnostic.Diagnostic],
) -> DiagnosticSet {
  { items: ReadOnlyArray::from_iter(items.iter()) }
}

///|
pub fn DiagnosticSet::empty() -> DiagnosticSet {
  { items: [] }
}

fn DiagnosticSet::from_array(
  items : Array[@diagnostic.Diagnostic],
) -> DiagnosticSet {
  { items: ReadOnlyArray::from_array(items) }
}

pub fn DiagnosticSet::is_empty(self : DiagnosticSet) -> Bool {
  self.items.is_empty()
}

pub fn DiagnosticSet::length(self : DiagnosticSet) -> Int {
  self.items.length()
}

pub fn DiagnosticSet::items(
  self : DiagnosticSet,
) -> ReadOnlyArray[@diagnostic.Diagnostic] {
  self.items
}

pub fn DiagnosticSet::format(self : DiagnosticSet) -> Array[String] {
  let out : Array[String] = []
  for diag in self.items {
    out.push(diag.format())
  }
  out
}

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

pub fn[R : @diagnostic.SourceResolver] DiagnosticSet::render_plain(
  self : DiagnosticSet,
  resolver : R,
) -> String raise @diagnostic.DiagnosticRenderError {
  @diagnostic.render_diagnostics_plain(self.items[:], resolver)
}

fn make_diagnostic(
  source_id : @diagnostic.SourceId,
  origin : String,
  start : Int,
  end : Int,
  message : String,
  code? : @diagnostic.DiagnosticCode,
) -> @diagnostic.Diagnostic {
  let safe_start = if start < 0 { 0 } else { start }
  let safe_end = if end < safe_start { safe_start } else { end }
  let range = @diagnostic.TextRange::from_offsets(safe_start, safe_end) catch {
    _ => abort("unreachable: validated diagnostic text range")
  }
  let span = @diagnostic.SourceSpan(source_id, range)
  let label = @diagnostic.DiagnosticLabel(Primary, span, Some(message))
  @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin(origin),
    severity=Error,
    message~,
    code=code,
    labels=[label],
  )
}

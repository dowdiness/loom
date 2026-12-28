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
/// Concatenate two diagnostic sets in order without mutating either input.
pub fn DiagnosticSet::concat(
  self : DiagnosticSet,
  other : DiagnosticSet,
) -> DiagnosticSet {
  if self.items.is_empty() {
    return other
  }
  if other.items.is_empty() {
    return self
  }
  let items : Array[@diagnostic.Diagnostic] = Array(
    capacity=self.items.length() + other.items.length(),
  )
  for diag in self.items {
    items.push(diag)
  }
  for diag in other.items {
    items.push(diag)
  }
  DiagnosticSet::from_array(items)
}

///|
pub fn DiagnosticSet::format(
  self : DiagnosticSet,
  line_index? : @diagnostic.LineIndex,
) -> Array[String] {
  let out : Array[String] = []
  for diag in self.items {
    out.push(diag.format(line_index?))
  }
  out
}

///|
pub fn[R : @diagnostic.SourceResolver] DiagnosticSet::render(
  self : DiagnosticSet,
  resolver : R,
  display? : &@diagnostic.TextDisplay,
) -> String raise @diagnostic.DiagnosticRenderError {
  @diagnostic.render(self.items[:], resolver, display?)
}

///|
/// Project every diagnostic in this set from `local_source` into
/// `projection.host_source()`.
pub fn[P : @diagnostic.TextProjection] DiagnosticSet::project(
  self : DiagnosticSet,
  local_source~ : @diagnostic.SourceId,
  projection~ : P,
) -> DiagnosticSet raise @diagnostic.DiagnosticProjectionError {
  if self.items.is_empty() {
    return self
  }
  let items : Array[@diagnostic.Diagnostic] = Array(
    capacity=self.items.length(),
  )
  for diag in self.items {
    items.push(diag.project(local_source, projection))
  }
  DiagnosticSet::from_array(items)
}

///|
/// Remap every diagnostic's label spans in this set through a `ChangeSet`
/// applied to `source_id`. Nonempty changes drop fixes targeting this source.
/// Empty changes still validate matching labels and preserve fixes.
pub fn DiagnosticSet::remap_labels(
  self : DiagnosticSet,
  source_id~ : @diagnostic.SourceId,
  through~ : @text_change.ChangeSet,
  start_bias? : @text_change.Bias,
  end_bias? : @text_change.Bias,
) -> DiagnosticSet raise @text_change.ChangeError {
  if self.items.is_empty() {
    return self
  }
  let items : Array[@diagnostic.Diagnostic] = Array(
    capacity=self.items.length(),
  )
  for diag in self.items {
    items.push(
      @diagnostic_text_change.remap_labels(
        diag,
        source_id~,
        through~,
        start_bias?,
        end_bias?,
      ),
    )
  }
  DiagnosticSet::from_array(items)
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
  let label = @diagnostic.DiagnosticLabel(Primary, span, message~)
  @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin(origin),
    severity=Error,
    message~,
    code?,
    labels=[label],
  )
}

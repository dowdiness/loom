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
pub fn DiagnosticSet::from_iter(
  iter : Iter[@diagnostic.Diagnostic],
) -> DiagnosticSet {
  { items: ReadOnlyArray::from_iter(iter), }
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
/// Return a new set with `diag` appended at the end.
pub fn DiagnosticSet::add(
  self : DiagnosticSet,
  diag : @diagnostic.Diagnostic,
) -> DiagnosticSet {
  if self.items.is_empty() {
    return DiagnosticSet::from_array([diag])
  }
  let items : Array[@diagnostic.Diagnostic] = Array(
    capacity=self.items.length() + 1,
  )
  for existing in self.items {
    items.push(existing)
  }
  items.push(diag)
  DiagnosticSet::from_array(items)
}

///|
/// Concatenate two diagnostic sets in order without mutating either input.
pub impl Add for DiagnosticSet with fn add(self, other) {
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
pub impl Default for DiagnosticSet with fn default() {
  DiagnosticSet::empty()
}

///|
/// Concatenate multiple diagnostic sets in a single allocation.
/// Empty inputs are skipped; when zero or one set is non-empty, no copy is
/// allocated.
pub fn DiagnosticSet::join(sets : ArrayView[DiagnosticSet]) -> DiagnosticSet {
  let mut total : Int32 = 0
  let mut non_empty_count : Int32 = 0
  let mut sole = DiagnosticSet::empty()
  for set in sets {
    let len = set.items.length()
    if len > 0 {
      total += len
      non_empty_count += 1
      sole = set
    }
  }
  if non_empty_count == 0 {
    return DiagnosticSet::empty()
  }
  if non_empty_count == 1 {
    return sole
  }
  let items : Array[@diagnostic.Diagnostic] = Array(capacity=total)
  for set in sets {
    for diag in set.items {
      items.push(diag)
    }
  }
  DiagnosticSet::from_array(items)
}

///|
/// Rebase every label and fix targeting `source_id` from 0-relative subtree
/// offsets by adding `by` UTF-16 code units.
///
/// Delegates to `project` with `@diagnostic.OffsetProjection` so both labels
/// and `DiagnosticFix` edits move together. Useful for rebasing cached subtree
/// diagnostics produced inside a memoized `CstFold`.
pub fn DiagnosticSet::rebase(
  self : DiagnosticSet,
  source_id~ : @diagnostic.SourceId,
  by~ : Int32,
) -> DiagnosticSet raise @diagnostic.DiagnosticProjectionError {
  if self.items.is_empty() || by == 0 {
    return self
  }
  let base_offset = @diagnostic.TextOffset(by) catch {
    err => raise @diagnostic.DiagnosticProjectionError::Build(err)
  }
  self.project(
    local_source=source_id,
    projection=@diagnostic.OffsetProjection(source_id, base_offset),
  )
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
/// Any syntax node, token, error, or range that carries UTF-16 start/end
/// offsets within a single source document.
pub(open) trait Spanned {
  fn offsets(Self) -> (Int32, Int32)
  fn range(Self) -> @diagnostic.TextRange raise @diagnostic.DiagnosticBuildError = _
}

///|
impl Spanned with fn range(self) {
  let (start, end) = self.offsets()
  @diagnostic.TextRange::from_offsets(start, end)
}

///|
pub impl Spanned for @seam.SyntaxNode with fn offsets(self) {
  (self.start(), self.end())
}

///|
pub impl Spanned for @seam.SyntaxToken with fn offsets(self) {
  (self.start(), self.end())
}

///|
pub impl Spanned for @seam.SyntaxElement with fn offsets(self) {
  match self {
    Node(node) => (node.start(), node.end())
    Token(token) => (token.start(), token.end())
  }
}

///|
pub impl Spanned for @seam.CardinalityError with fn offsets(self) {
  let CardinalityError(start~, end~, ..) = self
  (start, end)
}

///|
pub impl Spanned for @diagnostic.TextRange with fn offsets(self) {
  (self.start.value, self.end.value)
}

///|
/// Construct a `SourceSpan` in `source_id` from any `Spanned` target.
pub fn span(
  source_id : @diagnostic.SourceId,
  target : &Spanned,
) -> @diagnostic.SourceSpan raise @diagnostic.DiagnosticBuildError {
  @diagnostic.SourceSpan(source_id, target.range())
}

///|
/// Convert a `@seam.CardinalityError` into a `Diagnostic` anchored in
/// `source_id`. Raises `DiagnosticBuildError` when the error carries negative
/// or inverted offsets.
pub fn from_cardinality(
  source_id : @diagnostic.SourceId,
  err : @seam.CardinalityError,
  origin~ : String = "projection",
  severity~ : @diagnostic.DiagnosticSeverity = Error,
  code? : @diagnostic.DiagnosticCode,
  label_message? : String,
) -> @diagnostic.Diagnostic raise @diagnostic.DiagnosticBuildError {
  let CardinalityError(message~, ..) = err
  let primary_span = span(source_id, err)
  let label = @diagnostic.DiagnosticLabel(
    Primary,
    primary_span,
    message=label_message.unwrap_or(message),
  )
  @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin(origin),
    severity~,
    message~,
    code?,
    labels=[label],
  )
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

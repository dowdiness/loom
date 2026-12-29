///|
/// Mutable collector that binds a single `SourceId` and diagnostic `origin` for
/// imperative CST-to-IR lowering.
///
/// For memoized `CstFold` algebras, return pure `(Ast, DiagnosticSet)` pairs
/// and rebase cached subtree diagnostics with `DiagnosticSet::rebase` and `+`
/// instead of mutating a `DiagnosticLog`.
struct DiagnosticLog {
  source_id : @diagnostic.SourceId
  origin : @diagnostic.DiagnosticOrigin
  items : Array[@diagnostic.Diagnostic]
}

///|
/// Create a new `DiagnosticLog` bound to `source_id` and `origin`.
pub fn DiagnosticLog::DiagnosticLog(
  source_id~ : @diagnostic.SourceId,
  origin~ : String,
  initial? : DiagnosticSet,
) -> DiagnosticLog {
  let items : Array[@diagnostic.Diagnostic] = []
  if initial is Some(set) {
    for diag in set.items {
      items.push(diag)
    }
  }
  { source_id, origin: @diagnostic.DiagnosticOrigin(origin), items, }
}

///|
/// Create a `DiagnosticLog` seeded with `snapshot.source_id` and
/// `snapshot.diagnostics`.
pub fn DiagnosticLog::from(
  snapshot : ParseSnapshot,
  origin~ : String,
) -> DiagnosticLog {
  DiagnosticLog(
    source_id=snapshot.source_id,
    origin~,
    initial=snapshot.diagnostics,
  )
}

///|
pub fn DiagnosticLog::length(self : DiagnosticLog) -> Int32 {
  self.items.length()
}

///|
pub fn DiagnosticLog::is_empty(self : DiagnosticLog) -> Bool {
  self.items.is_empty()
}

///|
pub fn DiagnosticLog::iter(
  self : DiagnosticLog,
) -> Iter[@diagnostic.Diagnostic] {
  self.items.iter()
}

///|
/// Append a pre-built diagnostic.
pub fn DiagnosticLog::push(
  self : DiagnosticLog,
  diag : @diagnostic.Diagnostic,
) -> Unit {
  self.items.push(diag)
}

///|
/// Append every diagnostic from `set` in order.
pub fn DiagnosticLog::merge(self : DiagnosticLog, set : DiagnosticSet) -> Unit {
  for diag in set.items {
    self.items.push(diag)
  }
}

///|
/// Record a diagnostic anchored at `target` with the given `severity`.
/// Raises `DiagnosticBuildError` if `target` or any `also` entry carries
/// negative or inverted offsets.
pub fn DiagnosticLog::emit(
  self : DiagnosticLog,
  target : &Spanned,
  message : String,
  severity~ : @diagnostic.DiagnosticSeverity,
  code? : @diagnostic.DiagnosticCode,
  label_message? : String,
  notes~ : ArrayView[String] = [],
  fixes~ : ArrayView[@diagnostic.DiagnosticFix] = [],
  also~ : ArrayView[(&Spanned, String)] = [],
) -> Unit raise @diagnostic.DiagnosticBuildError {
  let labels : Array[@diagnostic.DiagnosticLabel] = Array(
    capacity=1 + also.length(),
  )
  let primary_span = span(self.source_id, target)
  labels.push(
    @diagnostic.DiagnosticLabel(
      Primary,
      primary_span,
      message=label_message.unwrap_or(message),
    ),
  )
  for pair in also {
    let (extra_target, extra_message) = pair
    let extra_span = span(self.source_id, extra_target)
    labels.push(
      @diagnostic.DiagnosticLabel(Secondary, extra_span, message=extra_message),
    )
  }
  self.items.push(
    @diagnostic.Diagnostic(
      origin=self.origin,
      severity~,
      message~,
      code?,
      labels=labels[:],
      notes~,
      fixes~,
    ),
  )
}

///|
/// Record an `Error` diagnostic anchored at `target`.
/// Raises `DiagnosticBuildError` if `target` or any `also` entry carries
/// negative or inverted offsets.
pub fn DiagnosticLog::error(
  self : DiagnosticLog,
  target : &Spanned,
  message : String,
  code? : @diagnostic.DiagnosticCode,
  label_message? : String,
  notes~ : ArrayView[String] = [],
  fixes~ : ArrayView[@diagnostic.DiagnosticFix] = [],
  also~ : ArrayView[(&Spanned, String)] = [],
) -> Unit raise @diagnostic.DiagnosticBuildError {
  self.emit(
    target,
    message,
    severity=Error,
    code?,
    label_message?,
    notes~,
    fixes~,
    also~,
  )
}

///|
/// Record a `Warning` diagnostic anchored at `target`.
/// Raises `DiagnosticBuildError` if `target` or any `also` entry carries
/// negative or inverted offsets.
pub fn DiagnosticLog::warning(
  self : DiagnosticLog,
  target : &Spanned,
  message : String,
  code? : @diagnostic.DiagnosticCode,
  label_message? : String,
  notes~ : ArrayView[String] = [],
  fixes~ : ArrayView[@diagnostic.DiagnosticFix] = [],
  also~ : ArrayView[(&Spanned, String)] = [],
) -> Unit raise @diagnostic.DiagnosticBuildError {
  self.emit(
    target,
    message,
    severity=Warning,
    code?,
    label_message?,
    notes~,
    fixes~,
    also~,
  )
}

///|
/// Run a `@seam.ElementQuery` validator or other closure that may raise
/// `CardinalityError`, recording any failure into `self` and returning `None`.
/// Raises `DiagnosticBuildError` if the caught `CardinalityError` carries
/// negative or inverted offsets.
pub fn[T] DiagnosticLog::capture(
  self : DiagnosticLog,
  f : () -> T raise @seam.CardinalityError,
  code? : @diagnostic.DiagnosticCode,
  severity~ : @diagnostic.DiagnosticSeverity = Error,
) -> T? raise @diagnostic.DiagnosticBuildError {
  Some(f()) catch {
    err => {
      let CardinalityError(message~, ..) = err
      self.emit(err, message, severity~, code?)
      None
    }
  }
}

///|
/// Return an immutable `DiagnosticSet` containing all recorded diagnostics.
pub fn DiagnosticLog::finish(self : DiagnosticLog) -> DiagnosticSet {
  DiagnosticSet::from_array(self.items.copy())
}

///|
/// Run `f` with a `DiagnosticLog` seeded from `self`, returning both the
/// computed value and the collected `DiagnosticSet`.
pub fn[T] ParseSnapshot::collect(
  self : ParseSnapshot,
  origin~ : String,
  f : (DiagnosticLog) -> T raise?,
) -> (T, DiagnosticSet) raise? {
  let log = DiagnosticLog::from(self, origin~)
  let value = f(log)
  (value, log.finish())
}

///|
/// Project `local_diags` from `self.inner.source_id` through `self.projection`
/// and append them to `self.diagnostics`.
pub fn[P : @diagnostic.TextProjection] ProjectedSnapshot::merge(
  self : ProjectedSnapshot[P],
  local_diags : DiagnosticSet,
) -> DiagnosticSet raise @diagnostic.DiagnosticProjectionError {
  let projected = local_diags.project(
    local_source=self.inner.source_id,
    projection=self.projection,
  )
  self.diagnostics + projected
}

///|
/// Run `f` with the 0-relative local `SyntaxNode` (`self.inner.syntax`) and a
/// `DiagnosticLog` bound to `self.inner.source_id`, then project the collected
/// diagnostics into the host frame and merge them with `self.diagnostics`.
///
/// Passing `self.inner.syntax` directly prevents accidentally mixing
/// host-shifted `projected.syntax()` offsets into a local-frame log.
pub fn[P : @diagnostic.TextProjection, T] ProjectedSnapshot::collect(
  self : ProjectedSnapshot[P],
  origin~ : String,
  f : (@seam.SyntaxNode, DiagnosticLog) -> T raise @diagnostic.DiagnosticBuildError,
) -> (T, DiagnosticSet) raise @diagnostic.DiagnosticProjectionError {
  let log = DiagnosticLog(source_id=self.inner.source_id, origin~)
  let value = f(self.inner.syntax, log) catch {
    err => raise @diagnostic.DiagnosticProjectionError::Build(err)
  }
  (value, self.merge(log.finish()))
}

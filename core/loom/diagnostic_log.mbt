///|
/// Mutable collector that binds a single `SourceId`, diagnostic `origin`, and
/// optional error cap for imperative CST-to-IR lowering.
///
/// For memoized `CstFold` algebras, return pure `(Ast, DiagnosticSet)` pairs
/// and rebase cached subtree diagnostics with `DiagnosticSet::shift` and `+`
/// instead of mutating a `DiagnosticLog`.
struct DiagnosticLog {
  source_id : @diagnostic.SourceId
  origin : @diagnostic.DiagnosticOrigin
  items : Array[@diagnostic.Diagnostic]
  max_errors : Int32?
  mut error_count : Int32
  mut dropped_count : Int32
}

///|
/// Create a new `DiagnosticLog` bound to `source_id` and `origin`.
pub fn DiagnosticLog::DiagnosticLog(
  source_id~ : @diagnostic.SourceId,
  origin~ : String,
  initial? : DiagnosticSet,
  max_errors? : Int32,
) -> DiagnosticLog {
  let items : Array[@diagnostic.Diagnostic] = []
  let mut error_count : Int32 = 0
  if initial is Some(set) {
    for diag in set.items {
      items.push(diag)
      if diag.severity == Error {
        error_count += 1
      }
    }
  }
  {
    source_id,
    origin: @diagnostic.DiagnosticOrigin(origin),
    items,
    max_errors,
    error_count,
    dropped_count: 0,
  }
}

///|
/// Create a `DiagnosticLog` seeded with `snapshot.source_id` and
/// `snapshot.diagnostics`.
pub fn DiagnosticLog::from(
  snapshot : ParseSnapshot,
  origin~ : String,
  max_errors? : Int32,
) -> DiagnosticLog {
  DiagnosticLog(
    source_id=snapshot.source_id,
    origin~,
    initial=snapshot.diagnostics,
    max_errors?,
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
pub fn DiagnosticLog::error_count(self : DiagnosticLog) -> Int32 {
  self.error_count
}

///|
pub fn DiagnosticLog::dropped_count(self : DiagnosticLog) -> Int32 {
  self.dropped_count
}

///|
pub fn DiagnosticLog::iter(
  self : DiagnosticLog,
) -> Iter[@diagnostic.Diagnostic] {
  self.items.iter()
}

///|
/// Append a pre-built diagnostic, enforcing `max_errors` when configured.
pub fn DiagnosticLog::push(
  self : DiagnosticLog,
  diag : @diagnostic.Diagnostic,
) -> Unit {
  if diag.severity == Error {
    if self.max_errors is Some(limit) && self.error_count >= limit {
      self.dropped_count += 1
      return
    }
    self.error_count += 1
  }
  self.items.push(diag)
}

///|
/// Append every diagnostic from `set` in order.
pub fn DiagnosticLog::merge(self : DiagnosticLog, set : DiagnosticSet) -> Unit {
  for diag in set.items {
    self.push(diag)
  }
}

///|
/// Record a diagnostic anchored at `target` with the given `severity`.
///
/// If `target.range()` or any `also` entry raises `DiagnosticBuildError`
/// (e.g., negative or inverted offsets from a custom `Spanned`), the invalid
/// label is omitted while preserving the diagnostic message, severity, code,
/// notes, and fixes.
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
) -> Unit {
  let labels : Array[@diagnostic.DiagnosticLabel] = []
  try {
    let primary_span = span(self.source_id, target)
    labels.push(
      @diagnostic.DiagnosticLabel(
        Primary,
        primary_span,
        message=label_message.unwrap_or(message),
      ),
    )
  } catch {
    _ => ()
  }
  for pair in also {
    let (extra_target, extra_message) = pair
    try {
      let extra_span = span(self.source_id, extra_target)
      labels.push(
        @diagnostic.DiagnosticLabel(
          Secondary,
          extra_span,
          message=extra_message,
        ),
      )
    } catch {
      _ => ()
    }
  }
  self.push(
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
pub fn DiagnosticLog::error(
  self : DiagnosticLog,
  target : &Spanned,
  message : String,
  code? : @diagnostic.DiagnosticCode,
  label_message? : String,
  notes~ : ArrayView[String] = [],
  fixes~ : ArrayView[@diagnostic.DiagnosticFix] = [],
  also~ : ArrayView[(&Spanned, String)] = [],
) -> Unit {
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
pub fn DiagnosticLog::warning(
  self : DiagnosticLog,
  target : &Spanned,
  message : String,
  code? : @diagnostic.DiagnosticCode,
  label_message? : String,
  notes~ : ArrayView[String] = [],
  fixes~ : ArrayView[@diagnostic.DiagnosticFix] = [],
  also~ : ArrayView[(&Spanned, String)] = [],
) -> Unit {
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
pub fn[T] DiagnosticLog::capture(
  self : DiagnosticLog,
  f : () -> T raise @seam.CardinalityError,
  code? : @diagnostic.DiagnosticCode,
  severity~ : @diagnostic.DiagnosticSeverity = Error,
) -> T? {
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
  max_errors? : Int32,
  f : (DiagnosticLog) -> T raise?,
) -> (T, DiagnosticSet) raise? {
  let log = DiagnosticLog::from(self, origin~, max_errors?)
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
  max_errors? : Int32,
  f : (@seam.SyntaxNode, DiagnosticLog) -> T,
) -> (T, DiagnosticSet) raise @diagnostic.DiagnosticProjectionError {
  let log = DiagnosticLog(source_id=self.inner.source_id, origin~, max_errors?)
  let value = f(self.inner.syntax, log)
  (value, self.merge(log.finish()))
}

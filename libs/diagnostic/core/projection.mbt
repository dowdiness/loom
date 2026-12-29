///|
/// Errors raised when projecting diagnostics or fixes into a host coordinate
/// frame.
#derive(Eq, Debug)
pub(all) suberror DiagnosticProjectionError {
  Build(DiagnosticBuildError)
  NonMonotonicProjectedFix(TextRange, TextRange)
  InvalidProjectedFix(DiagnosticFixError)
}

///|
/// Coordinate-frame projection from a 0-relative local source (such as an
/// embedded language slice, stripped blockquote block, or unescaped string
/// literal) into a host source.
///
/// Implementations separate lossy display mapping (`map_range_lossy`, used for
/// diagnostic labels) from exact edit mapping (`map_edit_exact`, used for
/// `DiagnosticFix` replacements):
/// - `map_range_lossy` may map a local span that crosses stripped host syntax
///   to its enclosing host range so squiggles still render cleanly.
/// - `map_edit_exact` receives the full `TextReplacement` (both local `range`
///   and `replacement` text) so non-linear hosts can rewrite or escape the
///   replacement text (for example, turning `\n` into `\n> ` inside Markdown
///   blockquotes or escaping `"` into `\"` inside JSON string literals), or
///   return `None` whenever the edit cannot be projected without corrupting
///   host syntax.
/// - `map_edit_exact` MUST preserve the non-decreasing order of disjoint local
///   edits; `DiagnosticFix::project` raises `NonMonotonicProjectedFix` if a
///   custom implementation reverses edit order.
pub(open) trait TextProjection {
  fn host_source(Self) -> SourceId
  fn map_range_lossy(Self, TextRange) -> TextRange? raise DiagnosticBuildError
  fn map_edit_exact(Self, TextReplacement) -> TextReplacement? raise DiagnosticBuildError
  fn verify_source(Self, local_source~ : StringView, host_source~ : StringView) -> Bool
}

///|
/// Contiguous 1-to-1 projection shifting local 0-relative offsets by a
/// validated non-negative `base_offset` into `host_source`.
#valtype
#derive(Eq, Debug)
pub struct OffsetProjection {
  host_source : SourceId
  base_offset : TextOffset
}

///|
pub fn OffsetProjection::OffsetProjection(
  host_source : SourceId,
  base_offset : TextOffset,
) -> OffsetProjection {
  { host_source, base_offset, }
}

///|
pub fn OffsetProjection::map_offset(
  self : OffsetProjection,
  offset : TextOffset,
) -> TextOffset raise DiagnosticBuildError {
  offset.shift(self.base_offset.value)
}

///|
pub fn OffsetProjection::map_range(
  self : OffsetProjection,
  range : TextRange,
) -> TextRange raise DiagnosticBuildError {
  range.shift(self.base_offset.value)
}

///|
pub impl TextProjection for OffsetProjection with fn host_source(self) {
  self.host_source
}

///|
pub impl TextProjection for OffsetProjection with fn map_range_lossy(
  self,
  range,
) {
  Some(self.map_range(range))
}

///|
pub impl TextProjection for OffsetProjection with fn map_edit_exact(self, edit) {
  Some(TextReplacement(self.map_range(edit.range), edit.replacement))
}

///|
fn is_trailing_surrogate(cu : UInt16) -> Bool {
  cu >= 0xDC00 && cu <= 0xDFFF
}

///|
pub impl TextProjection for OffsetProjection with fn verify_source(
  self,
  local_source~,
  host_source~,
) {
  let start = self.base_offset.value
  let local_len = local_source.length()
  let host_len = host_source.length()
  if start < 0 || local_len < 0 || start > host_len - local_len {
    return false
  }
  let end = start + local_len
  if start > 0 &&
    start < host_len &&
    is_trailing_surrogate(host_source.code_unit_at(start)) {
    return false
  }
  if end > 0 &&
    end < host_len &&
    is_trailing_surrogate(host_source.code_unit_at(end)) {
    return false
  }
  host_source[start:end] == local_source
}

///|
fn[P : TextProjection] SourceSpan::project(
  self : SourceSpan,
  local_source : SourceId,
  projection : P,
) -> SourceSpan? raise DiagnosticBuildError {
  if self.source_id != local_source {
    return Some(self)
  }
  match projection.map_range_lossy(self.range) {
    Some(mapped) => Some(SourceSpan(projection.host_source(), mapped))
    None => None
  }
}

///|
/// Atomically project `self` from `local_source` into
/// `projection.host_source()` using `map_edit_exact`.
///
/// - Fixes belonging to any other `SourceId` are returned unchanged.
/// - If any edit in `self.edits` cannot be mapped safely (`None`), the entire
///   fix is dropped (`None`) to prevent partial or host-corrupting edits.
/// - Verifies that projected edits preserve the non-decreasing order of
///   `self.edits` before constructing the host `DiagnosticFix`, raising
///   `DiagnosticProjectionError::NonMonotonicProjectedFix` on order reversal
///   and `DiagnosticProjectionError::InvalidProjectedFix` on overlapping or
///   duplicate projected edits.
pub fn[P : TextProjection] DiagnosticFix::project(
  self : DiagnosticFix,
  local_source : SourceId,
  projection : P,
) -> DiagnosticFix? raise DiagnosticProjectionError {
  if self.source_id != local_source {
    return Some(self)
  }
  let mapped_edits : Array[TextReplacement] = Array(
    capacity=self.edits.length(),
  )
  let mut prev_range : TextRange? = None
  for edit in self.edits {
    let mapped = projection.map_edit_exact(edit) catch {
      err => raise DiagnosticProjectionError::Build(err)
    }
    match mapped {
      Some(host_edit) => {
        match prev_range {
          Some(prev) =>
            if host_edit.range.start.value < prev.start.value ||
              (
                host_edit.range.start.value == prev.start.value &&
                host_edit.range.end.value < prev.end.value
              ) {
              raise DiagnosticProjectionError::NonMonotonicProjectedFix(
                prev,
                host_edit.range,
              )
            }
          None => ()
        }
        prev_range = Some(host_edit.range)
        mapped_edits.push(host_edit)
      }
      None => return None
    }
  }
  let projected = DiagnosticFix(
    projection.host_source(),
    title=self.title,
    applicability=self.applicability,
    edits=mapped_edits[:],
  ) catch {
    err => raise DiagnosticProjectionError::InvalidProjectedFix(err)
  }
  Some(projected)
}

///|
/// Project labels and fixes targeting `local_source` into
/// `projection.host_source()`.
///
/// Unlike `Diagnostic::shift` (which adjusts label offsets after an in-place
/// edit while leaving snapshot-bound fixes untouched), `project` translates a
/// complete diagnostic across coordinate frames:
/// - Labels targeting `local_source` are projected via `map_range_lossy`
///   (labels that return `None` are omitted).
/// - Fixes targeting `local_source` are projected atomically via
///   `DiagnosticFix::project` (unmappable fixes are omitted; order-reversing or
///   overlapping projected fixes from a broken custom `TextProjection` raise
///   `DiagnosticProjectionError`).
/// - Labels and fixes targeting any other `SourceId` are preserved unchanged.
pub fn[P : TextProjection] Diagnostic::project(
  self : Diagnostic,
  local_source : SourceId,
  projection : P,
) -> Diagnostic raise DiagnosticProjectionError {
  let labels : Array[DiagnosticLabel] = Array(capacity=self.labels.length())
  for label in self.labels {
    let mapped_span = label.span.project(local_source, projection) catch {
      err => raise DiagnosticProjectionError::Build(err)
    }
    match mapped_span {
      Some(span) =>
        labels.push(DiagnosticLabel(label.style, span, message?=label.message))
      None => ()
    }
  }
  let fixes : Array[DiagnosticFix] = Array(capacity=self.fixes.length())
  for fix in self.fixes {
    match fix.project(local_source, projection) {
      Some(projected_fix) => fixes.push(projected_fix)
      None => ()
    }
  }
  {
    ..self,
    labels: ReadOnlyArray::from_array(labels),
    fixes: ReadOnlyArray::from_array(fixes),
  }
}

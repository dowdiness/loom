///|
/// Error raised when constructing, slicing, or updating a host-anchored
/// embedded parser or snapshot.
#derive(Eq, @debug.Debug)
pub(all) suberror AnchorError {
  InvalidSliceBounds(start~ : Int32, end~ : Int32, host_length~ : Int32)
  InvalidUtf16Boundary(offset~ : Int32)
  HostLengthMismatch(expected~ : Int32, actual~ : Int32)
  HostSourceMismatch
  Invalidated
  Projection(@diagnostic.DiagnosticProjectionError)
}

///|
pub impl Show for AnchorError with fn output(self, logger) {
  match self {
    InvalidSliceBounds(start~, end~, host_length~) =>
      logger.write_string(
        "InvalidSliceBounds(start=\{start}, end=\{end}, host_length=\{host_length})",
      )
    InvalidUtf16Boundary(offset~) =>
      logger.write_string("InvalidUtf16Boundary(offset=\{offset})")
    HostLengthMismatch(expected~, actual~) =>
      logger.write_string(
        "HostLengthMismatch(expected=\{expected}, actual=\{actual})",
      )
    HostSourceMismatch =>
      logger.write_string(
        "HostSourceMismatch: host slice text did not match embedded source",
      )
    Invalidated =>
      logger.write_string(
        "Invalidated: anchored region was invalidated and requires reanchor",
      )
    Projection(err) =>
      logger.write_string("Projection(\{@debug.to_string(err)})")
  }
}

///|
pub extend AnchorError with Show::{to_string}

///|
/// Reason a host edit invalidated an anchored embedded region's delimiters, or
/// `AlreadyInvalidated` when a subsequent edit arrives before `reanchor`.
#derive(Eq, @debug.Debug)
pub(all) enum BoundaryEvent {
  StraddledStart(edit_start~ : Int32, edit_end~ : Int32)
  StraddledEnd(edit_start~ : Int32, edit_end~ : Int32)
  StraddledBoth(edit_start~ : Int32, edit_end~ : Int32)
  TouchedStart(edit_start~ : Int32, edit_end~ : Int32)
  TouchedEnd(edit_start~ : Int32, edit_end~ : Int32)
  AlreadyInvalidated
}

///|
/// Pure algebraic classification of a host `ChangeSet` against a half-open
/// UTF-16 region `[start, end)`.
///
/// For every non-invalidated outcome (`Unchanged`, `Shifted`, `Interior`),
/// `(new_start, new_end)` agrees with `changes.project_range(start, end,
/// start_bias~, end_bias~)`, and applying `local_changes` commutes with
/// slicing `changes.apply(host)[new_start..new_end]`.
#derive(Eq, @debug.Debug)
pub(all) enum HostEditPlan {
  Unchanged
  Shifted(new_start~ : Int32, new_end~ : Int32)
  Interior(
    new_start~ : Int32,
    new_end~ : Int32,
    local_changes~ : @text_change.ChangeSet,
  )
  BoundaryInvalidated(BoundaryEvent)
}

///|
fn is_low_surrogate(cu : UInt16) -> Bool {
  cu >= 0xDC00 && cu <= 0xDFFF
}

///|
/// Validate `[start, end)` against `host_source` bounds and UTF-16 code-unit
/// boundaries (matching `dowdiness/text_change`'s `is_valid_utf16_boundary`).
fn validate_slice_bounds(
  host_source : String,
  start : Int32,
  end : Int32,
) -> Unit raise AnchorError {
  let host_length = host_source.length()
  guard start >= 0 && start <= end && end <= host_length else {
    raise InvalidSliceBounds(start~, end~, host_length~)
  }
  if start > 0 &&
    start < host_length &&
    is_low_surrogate(host_source.code_unit_at(start)) {
    raise InvalidUtf16Boundary(offset=start)
  }
  if end > 0 &&
    end < host_length &&
    is_low_surrogate(host_source.code_unit_at(end)) {
    raise InvalidUtf16Boundary(offset=end)
  }
}

///|
fn verify_host_slice_matches(
  host_source : String,
  start : Int32,
  end : Int32,
  expected_local : String,
) -> Unit raise AnchorError {
  guard host_source[start:end] == expected_local[:] else {
    raise HostSourceMismatch
  }
}

///|
/// Partition a host `ChangeSet` against an embedded half-open region
/// `[start, end)` without requiring the host source text.
///
/// - Strictly prefix hunks (`edit.end < start`) and strictly suffix hunks
///   (`edit.start > end`) are filtered out so simultaneous multi-hunk
///   transactions preserve tight local `DamageRange`s and CST reuse.
/// - Non-empty edits that straddle or touch `start` or `end` (including
///   adjacent edits fused by `text_change` normalization) return
///   `BoundaryInvalidated` so host delimiters cannot be silently corrupted.
/// - Pure insertions directly at `start` or `end` follow `start_bias` and
///   `end_bias` identically to `ChangeSet::project_range`.
pub fn partition_host_changes(
  changes : @text_change.ChangeSet,
  start : Int32,
  end : Int32,
  start_bias~ : @text_change.Bias = After,
  end_bias~ : @text_change.Bias = Before,
) -> HostEditPlan raise @text_change.ChangeError {
  let (new_start, new_end) = changes.project_range(
    start,
    end,
    start_bias~,
    end_bias~,
  )
  let local_edits : Array[@text_change.Edit] = []
  let local_len = end - start
  for edit in changes.iter() {
    let es = edit.start
    let ee = edit.end
    // Strictly before or strictly after [start, end)
    if ee < start || es > end {
      continue
    }
    if es == ee {
      // Pure insertion at or inside [start, end]
      if start == end {
        // Empty region: only (Before, After) includes the insertion
        if start_bias is Before && end_bias is After {
          local_edits.push({ start: 0, end: 0, text: edit.text, })
        }
      } else if es == start {
        if start_bias is Before {
          local_edits.push({ start: 0, end: 0, text: edit.text, })
        }
      } else if es == end {
        if end_bias is After {
          local_edits.push({
            start: local_len,
            end: local_len,
            text: edit.text,
          })
        }
      } else {
        let local_pos = es - start
        local_edits.push({ start: local_pos, end: local_pos, text: edit.text, })
      }
    } else {
      // Non-empty deletion or replacement touching/overlapping [start, end)
      if es < start && ee > end {
        return BoundaryInvalidated(StraddledBoth(edit_start=es, edit_end=ee))
      }
      if es < start && ee > start {
        return BoundaryInvalidated(StraddledStart(edit_start=es, edit_end=ee))
      }
      if es < end && ee > end {
        return BoundaryInvalidated(StraddledEnd(edit_start=es, edit_end=ee))
      }
      if ee == start {
        return BoundaryInvalidated(TouchedStart(edit_start=es, edit_end=ee))
      }
      if es == end {
        return BoundaryInvalidated(TouchedEnd(edit_start=es, edit_end=ee))
      }
      // Fully inside [start, end] (start <= es < ee <= end)
      local_edits.push({ start: es - start, end: ee - start, text: edit.text, })
    }
  }
  if local_edits.is_empty() {
    if new_start == start && new_end == end {
      Unchanged
    } else {
      Shifted(new_start~, new_end~)
    }
  } else {
    let local_changes = @text_change.ChangeSet::without_source(
      old_length=local_len,
      edits=local_edits[:],
    )
    Interior(new_start~, new_end~, local_changes~)
  }
}

///|
/// Immutable host-projected view of a 0-relative `ParseSnapshot`.
///
/// Works uniformly for any `P : @diagnostic.TextProjection` (including
/// non-linear projections such as escaped string literals or stripped Markdown
/// blockquotes). Host-anchored `SyntaxNode` creation (`syntax`) and linear
/// re-anchoring (`shift_to`) are statically restricted to
/// `ProjectedSnapshot[@diagnostic.OffsetProjection]`.
///
/// Sealed via private fields so callers always construct instances through
/// `ProjectedSnapshot::ProjectedSnapshot` or `ProjectedSnapshot::from_offset`,
/// guaranteeing that `diagnostics` is eagerly projected from
/// `inner.diagnostics` and host span bounds are validated.
#derive(@debug.Debug)
pub struct ProjectedSnapshot[P] {
  inner : ParseSnapshot
  host_source : String
  projection : P
  diagnostics : DiagnosticSet
  priv offset_verified : Bool
}

///|
/// Wrap a 0-relative `ParseSnapshot` with `host_source` and any
/// `P : @diagnostic.TextProjection`, eagerly projecting `inner.diagnostics`
/// into `projection.host_source()`.
///
/// When `projection.map_range_lossy([0, inner.source.length()))` yields a host
/// range, this constructor validates that the mapped range lies within
/// `host_source` on valid UTF-16 code-unit boundaries. Non-linear projection
/// implementors remain responsible for internal hunk/escape correspondence
/// between `inner.source` and `host_source`. For contiguous
/// `OffsetProjection` snapshots, prefer `ProjectedSnapshot::from_offset` to
/// also verify exact slice text equality up front.
pub fn[P : @diagnostic.TextProjection] ProjectedSnapshot::ProjectedSnapshot(
  inner : ParseSnapshot,
  host_source : String,
  projection : P,
) -> ProjectedSnapshot[P] raise AnchorError {
  let local_full_range = @diagnostic.TextRange::from_offsets(
    0,
    inner.syntax.cst_node().text_len(),
  ) catch {
    err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
  }
  let mapped = projection.map_range_lossy(local_full_range) catch {
    err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
  }
  if mapped is Some(host_range) {
    validate_slice_bounds(
      host_source,
      host_range.start.value,
      host_range.end.value,
    )
  }
  let diagnostics = inner.diagnostics.project(
    local_source=inner.source_id,
    projection~,
  ) catch {
    err => raise Projection(err)
  }
  { inner, host_source, projection, diagnostics, offset_verified: false, }
}

///|
/// Construct a validated contiguous `ProjectedSnapshot[@diagnostic.OffsetProjection]`
/// verifying `Int32` offset overflow, `host_source` bounds and UTF-16
/// boundaries, and exact slice text equality against `inner.source`.
pub fn ProjectedSnapshot::from_offset(
  inner : ParseSnapshot,
  host_source : String,
  projection : @diagnostic.OffsetProjection,
) -> ProjectedSnapshot[@diagnostic.OffsetProjection] raise AnchorError {
  let cst = inner.syntax.cst_node()
  validate_offset_projection_cst(cst, projection) catch {
    err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
  }
  let start = projection.base_offset.value
  let end = start + cst.text_len()
  validate_slice_bounds(host_source, start, end)
  verify_host_slice_matches(host_source, start, end, inner.source)
  let diagnostics = inner.diagnostics.project(
    local_source=inner.source_id,
    projection~,
  ) catch {
    err => raise Projection(err)
  }
  { inner, host_source, projection, diagnostics, offset_verified: true, }
}

///|
pub impl[P : Eq] Eq for ProjectedSnapshot[P] with fn equal(self, other) {
  if physical_equal(self, other) {
    return true
  }
  self.projection == other.projection &&
  self.inner == other.inner &&
  self.diagnostics == other.diagnostics &&
  self.host_source == other.host_source
}

///|
/// Return the 0-relative `CstNode` of the underlying embedded parse.
pub fn[P] ProjectedSnapshot::cst_node(
  self : ProjectedSnapshot[P],
) -> @seam.CstNode {
  self.inner.syntax.cst_node()
}

///|
/// Return the host `SourceId` owned by `self.projection`.
pub fn[P : @diagnostic.TextProjection] ProjectedSnapshot::host_source_id(
  self : ProjectedSnapshot[P],
) -> @diagnostic.SourceId {
  self.projection.host_source()
}

///|
/// Resolve `self.projection.host_source()` to `self.host_source` for
/// diagnostic rendering.
pub impl[P : @diagnostic.TextProjection] @diagnostic.SourceResolver for ProjectedSnapshot[
  P,
] with fn resolve_source(self, source_id) {
  let host_id = self.projection.host_source()
  guard source_id == host_id else { return None }
  Some(@diagnostic.SourceSnapshot(host_id.0, self.host_source))
}

///|
fn validate_offset_projection_cst(
  cst : @seam.CstNode,
  projection : @diagnostic.OffsetProjection,
) -> Unit raise @diagnostic.DiagnosticBuildError {
  let local_range = @diagnostic.TextRange::from_offsets(0, cst.text_len())
  let _ = projection.map_range(local_range)
}

///|
/// Internal fast-path builder for callers that have already validated
/// `[base_offset, base_offset + inner.source.length())` bounds, UTF-16
/// boundaries, and exact slice text equality against `host_source`.
fn make_verified_offset_snapshot(
  inner : ParseSnapshot,
  host_source_id : @diagnostic.SourceId,
  base_offset : @diagnostic.TextOffset,
  host_source : String,
) -> ProjectedSnapshot[@diagnostic.OffsetProjection] raise AnchorError {
  let projection = @diagnostic.OffsetProjection(host_source_id, base_offset)
  validate_offset_projection_cst(inner.syntax.cst_node(), projection) catch {
    err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
  }
  let diagnostics = inner.diagnostics.project(
    local_source=inner.source_id,
    projection~,
  ) catch {
    err => raise Projection(err)
  }
  { inner, host_source, projection, diagnostics, offset_verified: true, }
}

///|
/// Return a host-anchored `SyntaxNode` positioned at
/// `self.projection.base_offset`.
///
/// Statically restricted to contiguous `OffsetProjection` so non-linear
/// projections cannot construct invalid single-offset syntax trees. Runs in
/// O(1) for snapshots produced by `parse_slice`, `from_offset`, `shift_to`, or
/// `AnchoredParser`; for snapshots built via the generic
/// `ProjectedSnapshot::ProjectedSnapshot` constructor, validates host bounds,
/// UTF-16 boundaries, and slice text equality before positioning.
pub fn ProjectedSnapshot::syntax(
  self : ProjectedSnapshot[@diagnostic.OffsetProjection],
) -> @seam.SyntaxNode raise AnchorError {
  let cst = self.inner.syntax.cst_node()
  if !self.offset_verified {
    validate_offset_projection_cst(cst, self.projection) catch {
      err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
    }
    let start = self.projection.base_offset.value
    let end = start + cst.text_len()
    validate_slice_bounds(self.host_source, start, end)
    verify_host_slice_matches(self.host_source, start, end, self.inner.source)
  }
  @seam.SyntaxNode(cst, offset=self.projection.base_offset.value)
}

///|
/// Re-anchor a contiguous `ProjectedSnapshot` to `base_offset` inside
/// `host_source` without re-lexing or re-parsing `inner` (O(1) `CstNode`
/// reuse).
///
/// Validates `Int32` offset overflow, `host_source` bounds and UTF-16
/// boundaries, and exact slice text equality (O(slice length) zero-allocation
/// `StringView` check), then re-projects `self.inner.diagnostics` (linear in
/// diagnostics, labels, and fix edits) so repeated shifts are idempotent and
/// drift-free.
pub fn ProjectedSnapshot::shift_to(
  self : ProjectedSnapshot[@diagnostic.OffsetProjection],
  base_offset : Int32,
  host_source : String,
) -> ProjectedSnapshot[@diagnostic.OffsetProjection] raise AnchorError {
  let offset = @diagnostic.TextOffset(base_offset) catch {
    err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
  }
  let projection = @diagnostic.OffsetProjection(
    self.projection.host_source,
    offset,
  )
  ProjectedSnapshot::from_offset(self.inner, host_source, projection)
}

///|
/// Parse a contiguous UTF-16 slice `[start, end)` of `host_source` in a
/// 0-relative local frame and return a `ProjectedSnapshot` anchored at `start`.
pub fn[T, K] Language::parse_slice(
  self : Language[T, K],
  host_source : String,
  start~ : Int32,
  end~ : Int32,
  host_source_id~ : @diagnostic.SourceId = default_source_id,
  local_source_id~ : @diagnostic.SourceId = default_source_id,
) -> ProjectedSnapshot[@diagnostic.OffsetProjection] raise AnchorError {
  validate_slice_bounds(host_source, start, end)
  let base_offset = @diagnostic.TextOffset(start) catch {
    err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
  }
  let slice = host_source[start:end].to_owned()
  let inner = self.parse_once(slice, source_id=local_source_id)
  make_verified_offset_snapshot(inner, host_source_id, base_offset, host_source)
}

///|
/// Outcome of staging (`HostEditOutcome[AnchoredDraft]`) or applying
/// (`HostEditOutcome[ProjectedSnapshot[@diagnostic.OffsetProjection]]`) a host
/// `ChangeSet` on an `AnchoredParser`.
#derive(Eq, @debug.Debug)
pub(all) enum HostEditOutcome[T] {
  Unchanged(T)
  Shifted(T)
  Reparsed(T)
  BoundaryInvalidated(BoundaryEvent)
}

///|
/// Uncommitted host-anchored incremental parse draft bound to its owning
/// `AnchoredParser`.
///
/// Inspect `snapshot`, `start`, `end`, `host_length`, and `base_host_revision`,
/// then call `commit()` in O(1) or discard with zero side effects.
pub struct AnchoredDraft {
  snapshot : ProjectedSnapshot[@diagnostic.OffsetProjection]
  start : Int32
  end : Int32
  host_length : Int32
  base_host_revision : Int32
  priv start_offset : @diagnostic.TextOffset
  priv anchor : AnchoredParser
  priv inner_draft : Draft?
  priv mut committed : Bool
}

///|
/// Resolve `self.snapshot.host_source_id()` to `self.snapshot.host_source` for
/// diagnostic rendering prior to commit.
pub impl @diagnostic.SourceResolver for AnchoredDraft with fn resolve_source(
  self,
  source_id,
) {
  @diagnostic.SourceResolver::resolve_source(self.snapshot, source_id)
}

///|
/// Verify that this `AnchoredDraft` is still based on its owning
/// `AnchoredParser`'s current non-invalidated `host_revision`, raising
/// `StaleDraft` otherwise.
pub fn AnchoredDraft::ensure_fresh(
  self : AnchoredDraft,
) -> Unit raise StaleDraft {
  guard !self.committed &&
    !self.anchor.invalidated &&
    self.anchor.host_revision == self.base_host_revision else {
    raise StaleDraft(
      base_revision=self.base_host_revision,
      current_revision=self.anchor.host_revision,
    )
  }
  if self.inner_draft is Some(draft) {
    draft.ensure_fresh()
  }
}

///|
/// Promote this staged `AnchoredDraft` to its owning `AnchoredParser` in O(1)
/// without re-lexing or re-parsing.
pub fn AnchoredDraft::commit(
  self : AnchoredDraft,
) -> ProjectedSnapshot[@diagnostic.OffsetProjection] raise StaleDraft {
  self.ensure_fresh()
  if self.inner_draft is Some(draft) {
    let _ = draft.commit()
  }
  self.committed = true
  self.anchor.host_length = self.host_length
  self.anchor.start = self.start_offset
  self.anchor.end = self.end
  self.anchor.host_revision = self.base_host_revision + 1
  self.snapshot
}

///|
/// Stateful incremental parser anchored to a contiguous UTF-16 region
/// `[start, end)` inside a host document.
///
/// Keeps the underlying `Parser` 100% 0-relative and does not duplicate the
/// host `String` per region; callers pass the already-updated `new_host_source`
/// once per host transaction.
struct AnchoredParser {
  parser : Parser
  host_source_id : @diagnostic.SourceId
  mut host_length : Int32
  mut start : @diagnostic.TextOffset
  mut end : Int32
  mut host_revision : Int32
  mut invalidated : Bool
}

///|
/// Create an `AnchoredParser` for the contiguous UTF-16 slice `[start, end)`
/// of `host_source`.
pub fn[T, K] AnchoredParser::AnchoredParser(
  host_source : String,
  language : Language[T, K],
  start~ : Int32,
  end~ : Int32,
  host_source_id~ : @diagnostic.SourceId = default_source_id,
  local_source_id~ : @diagnostic.SourceId = default_source_id,
) -> AnchoredParser raise AnchorError {
  validate_slice_bounds(host_source, start, end)
  let start_offset = @diagnostic.TextOffset(start) catch {
    err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
  }
  let slice = host_source[start:end].to_owned()
  let parser = Parser(slice, language, source_id=local_source_id)
  {
    parser,
    host_source_id,
    host_length: host_source.length(),
    start: start_offset,
    end,
    host_revision: 0,
    invalidated: false,
  }
}

///|
/// Return the host `SourceId` associated with this anchor.
pub fn AnchoredParser::host_source_id(
  self : AnchoredParser,
) -> @diagnostic.SourceId {
  self.host_source_id
}

///|
/// Return the expected UTF-16 length of the host document at the current
/// committed revision.
pub fn AnchoredParser::host_length(self : AnchoredParser) -> Int32 {
  self.host_length
}

///|
/// Return the current UTF-16 start offset of the anchored slice in the host.
pub fn AnchoredParser::start(self : AnchoredParser) -> Int32 {
  self.start.value
}

///|
/// Return the current UTF-16 end offset of the anchored slice in the host.
pub fn AnchoredParser::end(self : AnchoredParser) -> Int32 {
  self.end
}

///|
/// Return the monotonic revision counter incremented on every commit,
/// invalidation transition, and `reanchor`.
pub fn AnchoredParser::host_revision(self : AnchoredParser) -> Int32 {
  self.host_revision
}

///|
/// Return `true` if a delimiter-touching host edit invalidated this anchor and
/// `reanchor` has not yet been called.
pub fn AnchoredParser::is_invalidated(self : AnchoredParser) -> Bool {
  self.invalidated
}

///|
/// Return the current `OffsetProjection` for this anchor.
pub fn AnchoredParser::projection(
  self : AnchoredParser,
) -> @diagnostic.OffsetProjection {
  @diagnostic.OffsetProjection(self.host_source_id, self.start)
}

///|
/// Build a `ProjectedSnapshot` for the current committed state against
/// `host_source`, rejecting invalidated anchors (`AnchorError::Invalidated`)
/// and verifying `host_source.length() == self.host_length`, UTF-16 slice
/// boundaries, and exact slice text equality against the embedded source.
pub fn AnchoredParser::snapshot(
  self : AnchoredParser,
  host_source : String,
) -> ProjectedSnapshot[@diagnostic.OffsetProjection] raise AnchorError {
  guard !self.invalidated else { raise Invalidated }
  guard host_source.length() == self.host_length else {
    raise HostLengthMismatch(
      expected=self.host_length,
      actual=host_source.length(),
    )
  }
  validate_slice_bounds(host_source, self.start.value, self.end)
  let inner = self.parser.snapshot()
  verify_host_slice_matches(
    host_source,
    self.start.value,
    self.end,
    inner.source,
  )
  make_verified_offset_snapshot(
    inner,
    self.host_source_id,
    self.start,
    host_source,
  )
}

///|
/// Stage `host_changes` (already applied to produce `new_host_source`) against
/// this anchor without mutating committed anchor or inner parser state.
///
/// Supports atomic multi-region host transactions via `AnchoredDraft::ensure_fresh`
/// and `AnchoredDraft::commit`.
pub fn AnchoredParser::draft_host_changes(
  self : AnchoredParser,
  host_changes : @text_change.ChangeSet,
  new_host_source : String,
  start_bias~ : @text_change.Bias = After,
  end_bias~ : @text_change.Bias = Before,
) -> HostEditOutcome[AnchoredDraft] raise AnchorError {
  if self.invalidated {
    return BoundaryInvalidated(AlreadyInvalidated)
  }
  guard host_changes.old_length == self.host_length else {
    raise HostLengthMismatch(
      expected=self.host_length,
      actual=host_changes.old_length,
    )
  }
  guard new_host_source.length() == host_changes.new_length else {
    raise HostLengthMismatch(
      expected=host_changes.new_length,
      actual=new_host_source.length(),
    )
  }
  let plan = partition_host_changes(
    host_changes,
    self.start.value,
    self.end,
    start_bias~,
    end_bias~,
  ) catch {
    @text_change.OutOfBounds(start~, end~, old_length~) =>
      raise InvalidSliceBounds(start~, end~, host_length=old_length)
    @text_change.InvalidBoundary(offset~) =>
      raise InvalidUtf16Boundary(offset=self.start.value + offset)
    @text_change.LengthMismatch(expected~, actual~) =>
      raise HostLengthMismatch(expected~, actual~)
    err =>
      abort(
        "internal invariant violated: unexpected ChangeError from partition_host_changes: \{err}",
      )
  }
  match plan {
    BoundaryInvalidated(event) => BoundaryInvalidated(event)
    Unchanged => {
      validate_slice_bounds(new_host_source, self.start.value, self.end)
      let inner = self.parser.snapshot()
      verify_host_slice_matches(
        new_host_source,
        self.start.value,
        self.end,
        inner.source,
      )
      let snapshot = make_verified_offset_snapshot(
        inner,
        self.host_source_id,
        self.start,
        new_host_source,
      )
      Unchanged({
        snapshot,
        start: self.start.value,
        end: self.end,
        host_length: host_changes.new_length,
        base_host_revision: self.host_revision,
        start_offset: self.start,
        anchor: self,
        inner_draft: None,
        committed: false,
      })
    }
    Shifted(new_start~, new_end~) => {
      validate_slice_bounds(new_host_source, new_start, new_end)
      let new_start_offset = @diagnostic.TextOffset(new_start) catch {
        err =>
          raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
      }
      let inner = self.parser.snapshot()
      verify_host_slice_matches(
        new_host_source,
        new_start,
        new_end,
        inner.source,
      )
      let snapshot = make_verified_offset_snapshot(
        inner,
        self.host_source_id,
        new_start_offset,
        new_host_source,
      )
      Shifted({
        snapshot,
        start: new_start,
        end: new_end,
        host_length: host_changes.new_length,
        base_host_revision: self.host_revision,
        start_offset: new_start_offset,
        anchor: self,
        inner_draft: None,
        committed: false,
      })
    }
    Interior(new_start~, new_end~, local_changes~) => {
      validate_slice_bounds(new_host_source, new_start, new_end)
      let new_start_offset = @diagnostic.TextOffset(new_start) catch {
        err =>
          raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
      }
      let inner_draft = self.parser.draft_changes(local_changes) catch {
        SourceMismatch => {
          let _ = local_changes.apply(self.parser.snapshot().source) catch {
            @text_change.InvalidBoundary(offset~) =>
              raise InvalidUtf16Boundary(offset=self.start.value + offset)
            _ => raise HostSourceMismatch
          }
          raise HostSourceMismatch
        }
      }
      verify_host_slice_matches(
        new_host_source,
        new_start,
        new_end,
        inner_draft.source,
      )
      let snapshot = make_verified_offset_snapshot(
        inner_draft.next_snapshot,
        self.host_source_id,
        new_start_offset,
        new_host_source,
      )
      Reparsed({
        snapshot,
        start: new_start,
        end: new_end,
        host_length: host_changes.new_length,
        base_host_revision: self.host_revision,
        start_offset: new_start_offset,
        anchor: self,
        inner_draft: Some(inner_draft),
        committed: false,
      })
    }
  }
}

///|
fn commit_fresh_draft(
  draft : AnchoredDraft,
) -> ProjectedSnapshot[@diagnostic.OffsetProjection] {
  draft.commit() catch {
    _ => abort("internal invariant violated: fresh AnchoredDraft was stale")
  }
}

///|
/// Apply `host_changes` (already applied to produce `new_host_source`) to this
/// anchor, committing in O(1) on `Unchanged`/`Shifted`/`Reparsed` or marking
/// the anchor invalidated (and incrementing `host_revision` to invalidate any
/// previously staged drafts) until `reanchor` on `BoundaryInvalidated`.
pub fn AnchoredParser::apply_host_changes(
  self : AnchoredParser,
  host_changes : @text_change.ChangeSet,
  new_host_source : String,
  start_bias~ : @text_change.Bias = After,
  end_bias~ : @text_change.Bias = Before,
) -> HostEditOutcome[ProjectedSnapshot[@diagnostic.OffsetProjection]] raise AnchorError {
  match
    self.draft_host_changes(
      host_changes,
      new_host_source,
      start_bias~,
      end_bias~,
    ) {
    BoundaryInvalidated(event) => {
      if !self.invalidated {
        self.invalidated = true
        self.host_revision = self.host_revision + 1
      }
      BoundaryInvalidated(event)
    }
    Unchanged(draft) => Unchanged(commit_fresh_draft(draft))
    Shifted(draft) => Shifted(commit_fresh_draft(draft))
    Reparsed(draft) => Reparsed(commit_fresh_draft(draft))
  }
}

///|
/// Re-anchor this parser to a newly located UTF-16 slice `[start, end)` in
/// `host_source`, clearing any `BoundaryInvalidated` state atomically.
///
/// If the new slice text is identical to the currently parsed local source
/// (checked via zero-allocation `StringView` comparison), the existing
/// 0-relative `ParseSnapshot` and `CstNode` are reused without re-lexing or
/// re-parsing, and diagnostics are re-projected to `start`.
pub fn AnchoredParser::reanchor(
  self : AnchoredParser,
  host_source : String,
  start~ : Int32,
  end~ : Int32,
) -> ProjectedSnapshot[@diagnostic.OffsetProjection] raise AnchorError {
  validate_slice_bounds(host_source, start, end)
  let start_offset = @diagnostic.TextOffset(start) catch {
    err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
  }
  let slice_view = host_source[start:end]
  let prev = self.parser.current
  let (inner, replaced) = if slice_view == prev.source[:] {
    (prev, false)
  } else {
    (
      (self.parser.reparse_full)(
        prev.source_id,
        slice_view.to_owned(),
        prev.revision + 1,
      ),
      true,
    )
  }
  let snapshot = make_verified_offset_snapshot(
    inner,
    self.host_source_id,
    start_offset,
    host_source,
  )
  if replaced {
    self.parser.current = inner
  }
  self.host_length = host_source.length()
  self.start = start_offset
  self.end = end
  self.host_revision = self.host_revision + 1
  self.invalidated = false
  snapshot
}

///|
/// Error raised when constructing, slicing, or updating a host-anchored
/// embedded parser or snapshot.
#derive(Eq, @debug.Debug)
pub(all) suberror AnchorError {
  InvalidSliceBounds(start~ : Int32, end~ : Int32, host_length~ : Int32)
  InvalidUtf16Boundary(offset~ : Int32)
  HostLengthMismatch(expected~ : Int32, actual~ : Int32)
  HostSourceMismatch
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
        "HostSourceMismatch: local ChangeSet did not match embedded source",
      )
    Projection(err) =>
      logger.write_string("Projection(\{@debug.to_string(err)})")
  }
}

///|
pub extend AnchorError with Show::{to_string}

///|
/// Reason a host edit invalidated an anchored embedded region's delimiters.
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
fn is_high_surrogate(cu : UInt16) -> Bool {
  cu >= 0xD800 && cu <= 0xDBFF
}

///|
fn is_low_surrogate(cu : UInt16) -> Bool {
  cu >= 0xDC00 && cu <= 0xDFFF
}

///|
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
    is_high_surrogate(host_source.code_unit_at(start - 1)) &&
    is_low_surrogate(host_source.code_unit_at(start)) {
    raise InvalidUtf16Boundary(offset=start)
  }
  if end > 0 &&
    end < host_length &&
    is_high_surrogate(host_source.code_unit_at(end - 1)) &&
    is_low_surrogate(host_source.code_unit_at(end)) {
    raise InvalidUtf16Boundary(offset=end)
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
/// blockquotes). Host-anchored `SyntaxNode` creation (`syntax`) and O(1)
/// linear shifting (`shift_to`) are statically restricted to
/// `ProjectedSnapshot[@diagnostic.OffsetProjection]`.
#derive(@debug.Debug)
pub struct ProjectedSnapshot[P] {
  inner : ParseSnapshot
  host_source : String
  projection : P
  diagnostics : DiagnosticSet
  priv _sealed : Unit
}

///|
/// Wrap a 0-relative `ParseSnapshot` with `host_source` and `projection`,
/// eagerly projecting `inner.diagnostics` into `projection.host_source()`.
pub fn[P : @diagnostic.TextProjection] ProjectedSnapshot::ProjectedSnapshot(
  inner : ParseSnapshot,
  host_source : String,
  projection : P,
) -> ProjectedSnapshot[P] raise @diagnostic.DiagnosticProjectionError {
  let diagnostics = inner.diagnostics.project(
    local_source=inner.source_id,
    projection~,
  )
  { inner, host_source, projection, diagnostics, _sealed: (), }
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
/// Return an O(1) host-anchored `SyntaxNode` positioned at
/// `self.projection.base_offset`.
///
/// Statically restricted to contiguous `OffsetProjection` so non-linear
/// projections cannot construct invalid single-offset syntax trees.
pub fn ProjectedSnapshot::syntax(
  self : ProjectedSnapshot[@diagnostic.OffsetProjection],
) -> @seam.SyntaxNode raise @diagnostic.DiagnosticBuildError {
  let cst = self.inner.syntax.cst_node()
  validate_offset_projection_cst(cst, self.projection)
  @seam.SyntaxNode(cst, offset=self.projection.base_offset.value)
}

///|
/// Shift a contiguous `ProjectedSnapshot` to `base_offset` inside
/// `host_source` in O(1) without re-parsing `inner`.
///
/// Diagnostics are always re-projected from `self.inner.diagnostics`, making
/// repeated shifts idempotent and drift-free.
pub fn ProjectedSnapshot::shift_to(
  self : ProjectedSnapshot[@diagnostic.OffsetProjection],
  base_offset : @diagnostic.TextOffset,
  host_source : String,
) -> ProjectedSnapshot[@diagnostic.OffsetProjection] raise @diagnostic.DiagnosticProjectionError {
  let projection = @diagnostic.OffsetProjection(
    self.projection.host_source,
    base_offset,
  )
  validate_offset_projection_cst(self.inner.syntax.cst_node(), projection) catch {
    err => raise @diagnostic.DiagnosticProjectionError::Build(err)
  }
  ProjectedSnapshot(self.inner, host_source, projection)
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
  let projection = @diagnostic.OffsetProjection(host_source_id, base_offset)
  validate_offset_projection_cst(inner.syntax.cst_node(), projection) catch {
    err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
  }
  ProjectedSnapshot(inner, host_source, projection) catch {
    err => raise Projection(err)
  }
}

///|
/// Outcome of applying a host `ChangeSet` to an `AnchoredParser`.
#derive(@debug.Debug)
pub(all) enum HostEditOutcome {
  Unchanged(ProjectedSnapshot[@diagnostic.OffsetProjection])
  Shifted(ProjectedSnapshot[@diagnostic.OffsetProjection])
  Reparsed(ProjectedSnapshot[@diagnostic.OffsetProjection])
  BoundaryInvalidated(BoundaryEvent)
}

///|
/// Outcome of staging a host `ChangeSet` on an `AnchoredParser` without
/// mutating committed anchor or parser state.
pub(all) enum AnchoredDraftOutcome {
  Unchanged(AnchoredDraft)
  Shifted(AnchoredDraft)
  Reparsed(AnchoredDraft)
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
  priv anchor : AnchoredParser
  priv inner_draft : Draft?
  priv mut committed : Bool
}

///|
/// Verify that this `AnchoredDraft` is still based on its owning
/// `AnchoredParser`'s current `host_revision`, raising `StaleDraft` otherwise.
pub fn AnchoredDraft::ensure_fresh(
  self : AnchoredDraft,
) -> Unit raise StaleDraft {
  guard !self.committed && self.anchor.host_revision == self.base_host_revision else {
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
  self.anchor.start = self.start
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
  mut start : Int32
  mut end : Int32
  mut host_revision : Int32
  mut invalidated : Bool
}

///|
/// Create an `AnchoredParser` for the contiguous UTF-16 slice `[start, end)`
/// of `host_source`.
pub fn[T, K] AnchoredParser::AnchoredParser(
  host_source : String,
  start~ : Int32,
  end~ : Int32,
  language : Language[T, K],
  host_source_id~ : @diagnostic.SourceId = default_source_id,
  local_source_id~ : @diagnostic.SourceId = default_source_id,
) -> AnchoredParser raise AnchorError {
  validate_slice_bounds(host_source, start, end)
  let slice = host_source[start:end].to_owned()
  let parser = Parser(slice, language, source_id=local_source_id)
  {
    parser,
    host_source_id,
    host_length: host_source.length(),
    start,
    end,
    host_revision: 0,
    invalidated: false,
  }
}

///|
pub fn AnchoredParser::host_source_id(
  self : AnchoredParser,
) -> @diagnostic.SourceId {
  self.host_source_id
}

///|
pub fn AnchoredParser::host_length(self : AnchoredParser) -> Int32 {
  self.host_length
}

///|
pub fn AnchoredParser::start(self : AnchoredParser) -> Int32 {
  self.start
}

///|
pub fn AnchoredParser::end(self : AnchoredParser) -> Int32 {
  self.end
}

///|
pub fn AnchoredParser::host_revision(self : AnchoredParser) -> Int32 {
  self.host_revision
}

///|
pub fn AnchoredParser::is_invalidated(self : AnchoredParser) -> Bool {
  self.invalidated
}

///|
/// Return the current `OffsetProjection` for this anchor.
pub fn AnchoredParser::projection(
  self : AnchoredParser,
) -> @diagnostic.OffsetProjection raise @diagnostic.DiagnosticBuildError {
  @diagnostic.OffsetProjection(
    self.host_source_id,
    @diagnostic.TextOffset(self.start),
  )
}

///|
/// Build a `ProjectedSnapshot` for the current committed state against
/// `host_source` (verifying `host_source.length() == self.host_length`).
pub fn AnchoredParser::snapshot(
  self : AnchoredParser,
  host_source : String,
) -> ProjectedSnapshot[@diagnostic.OffsetProjection] raise AnchorError {
  guard host_source.length() == self.host_length else {
    raise HostLengthMismatch(
      expected=self.host_length,
      actual=host_source.length(),
    )
  }
  let projection = self.projection() catch {
    err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
  }
  let inner = self.parser.snapshot()
  validate_offset_projection_cst(inner.syntax.cst_node(), projection) catch {
    err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
  }
  ProjectedSnapshot(inner, host_source, projection) catch {
    err => raise Projection(err)
  }
}

///|
fn make_projected_offset_snapshot(
  inner : ParseSnapshot,
  host_source_id : @diagnostic.SourceId,
  base_offset : Int32,
  host_source : String,
) -> ProjectedSnapshot[@diagnostic.OffsetProjection] raise AnchorError {
  let offset = @diagnostic.TextOffset(base_offset) catch {
    err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
  }
  let projection = @diagnostic.OffsetProjection(host_source_id, offset)
  validate_offset_projection_cst(inner.syntax.cst_node(), projection) catch {
    err => raise Projection(@diagnostic.DiagnosticProjectionError::Build(err))
  }
  ProjectedSnapshot(inner, host_source, projection) catch {
    err => raise Projection(err)
  }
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
) -> AnchoredDraftOutcome raise AnchorError {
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
    self.start,
    self.end,
    start_bias~,
    end_bias~,
  ) catch {
    _ =>
      raise InvalidSliceBounds(
        start=self.start,
        end=self.end,
        host_length=host_changes.old_length,
      )
  }
  match plan {
    BoundaryInvalidated(event) => BoundaryInvalidated(event)
    Unchanged => {
      validate_slice_bounds(new_host_source, self.start, self.end)
      let snapshot = make_projected_offset_snapshot(
        self.parser.snapshot(),
        self.host_source_id,
        self.start,
        new_host_source,
      )
      Unchanged({
        snapshot,
        start: self.start,
        end: self.end,
        host_length: host_changes.new_length,
        base_host_revision: self.host_revision,
        anchor: self,
        inner_draft: None,
        committed: false,
      })
    }
    Shifted(new_start~, new_end~) => {
      validate_slice_bounds(new_host_source, new_start, new_end)
      let snapshot = make_projected_offset_snapshot(
        self.parser.snapshot(),
        self.host_source_id,
        new_start,
        new_host_source,
      )
      Shifted({
        snapshot,
        start: new_start,
        end: new_end,
        host_length: host_changes.new_length,
        base_host_revision: self.host_revision,
        anchor: self,
        inner_draft: None,
        committed: false,
      })
    }
    Interior(new_start~, new_end~, local_changes~) => {
      validate_slice_bounds(new_host_source, new_start, new_end)
      let inner_draft = self.parser.draft_changes(local_changes) catch {
        _ => raise HostSourceMismatch
      }
      let snapshot = make_projected_offset_snapshot(
        inner_draft.next_snapshot,
        self.host_source_id,
        new_start,
        new_host_source,
      )
      Reparsed({
        snapshot,
        start: new_start,
        end: new_end,
        host_length: host_changes.new_length,
        base_host_revision: self.host_revision,
        anchor: self,
        inner_draft: Some(inner_draft),
        committed: false,
      })
    }
  }
}

///|
/// Apply `host_changes` (already applied to produce `new_host_source`) to this
/// anchor, committing in O(1) on `Unchanged`/`Shifted`/`Reparsed` or marking
/// the anchor invalidated until `reanchor` on `BoundaryInvalidated`.
pub fn AnchoredParser::apply_host_changes(
  self : AnchoredParser,
  host_changes : @text_change.ChangeSet,
  new_host_source : String,
  start_bias~ : @text_change.Bias = After,
  end_bias~ : @text_change.Bias = Before,
) -> HostEditOutcome raise AnchorError {
  match
    self.draft_host_changes(
      host_changes,
      new_host_source,
      start_bias~,
      end_bias~,
    ) {
    BoundaryInvalidated(event) => {
      self.invalidated = true
      BoundaryInvalidated(event)
    }
    Unchanged(draft) => {
      let snap = draft.commit() catch {
        _ => abort("internal invariant violated: fresh AnchoredDraft was stale")
      }
      Unchanged(snap)
    }
    Shifted(draft) => {
      let snap = draft.commit() catch {
        _ => abort("internal invariant violated: fresh AnchoredDraft was stale")
      }
      Shifted(snap)
    }
    Reparsed(draft) => {
      let snap = draft.commit() catch {
        _ => abort("internal invariant violated: fresh AnchoredDraft was stale")
      }
      Reparsed(snap)
    }
  }
}

///|
/// Re-anchor this parser to a newly located UTF-16 slice `[start, end)` in
/// `host_source`, clearing any `BoundaryInvalidated` state.
///
/// If the new slice text is identical to the currently parsed local source,
/// the existing 0-relative `ParseSnapshot` and `CstNode` are reused in O(1)
/// without re-parsing.
pub fn AnchoredParser::reanchor(
  self : AnchoredParser,
  host_source : String,
  start~ : Int32,
  end~ : Int32,
) -> ProjectedSnapshot[@diagnostic.OffsetProjection] raise AnchorError {
  validate_slice_bounds(host_source, start, end)
  let slice = host_source[start:end].to_owned()
  let inner = if slice == self.parser.snapshot().source {
    self.parser.snapshot()
  } else {
    self.parser.replace_source(slice)
  }
  let snapshot = make_projected_offset_snapshot(
    inner,
    self.host_source_id,
    start,
    host_source,
  )
  self.host_length = host_source.length()
  self.start = start
  self.end = end
  self.host_revision = self.host_revision + 1
  self.invalidated = false
  snapshot
}

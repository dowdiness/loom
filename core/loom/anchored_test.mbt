///|
fn anchored_test_lang() -> @loom.Language[StmtTok, StmtKind] {
  make_stmt_lang(@loom.Lexer::stateless(stmt_lex_stateless_step))
}

///|
/// Non-linear test projection simulating a Markdown blockquote where every line
/// in the host starts with `"> "` (2 code units) after a fixed header offset.
struct BlockquoteTestProjection {
  host_source : @diagnostic.SourceId
  line_starts : ReadOnlyArray[Int32]
  local_line_starts : ReadOnlyArray[Int32]
}

///|
fn BlockquoteTestProjection::map_offset(
  self : BlockquoteTestProjection,
  local_off : Int32,
) -> Int32 {
  let mut line = 0
  for i = 0; i < self.local_line_starts.length(); i = i + 1 {
    if self.local_line_starts[i] <= local_off {
      line = i
    }
  }
  self.line_starts[line] + (local_off - self.local_line_starts[line])
}

///|
impl @diagnostic.TextProjection for BlockquoteTestProjection with fn verify_source(
  self,
  local_source~,
  host_source~,
) {
  let lines = self.local_line_starts.length()
  for i = 0; i < lines; i = i + 1 {
    let l_start = self.local_line_starts[i]
    let l_end = if i + 1 < lines {
      self.local_line_starts[i + 1] - 1
    } else {
      local_source.length()
    }
    let h_start = self.line_starts[i]
    let h_end = h_start + (l_end - l_start)
    if l_start < 0 ||
      l_end < l_start ||
      l_end > local_source.length() ||
      h_start < 0 ||
      h_end > host_source.length() {
      return false
    }
    if local_source[l_start:l_end] != host_source[h_start:h_end] {
      return false
    }
  }
  true
}

///|
impl @diagnostic.TextProjection for BlockquoteTestProjection with fn host_source(
  self,
) {
  self.host_source
}

///|
impl @diagnostic.TextProjection for BlockquoteTestProjection with fn map_range_lossy(
  self,
  range,
) {
  let host_start = self.map_offset(range.start.value)
  let host_end = self.map_offset(range.end.value)
  Some(@diagnostic.TextRange::from_offsets(host_start, host_end))
}

///|
impl @diagnostic.TextProjection for BlockquoteTestProjection with fn map_edit_exact(
  self,
  edit,
) {
  if edit.replacement.contains("\n") {
    return None
  }
  let host_start = self.map_offset(edit.range.start.value)
  let host_end = self.map_offset(edit.range.end.value)
  Some(
    @diagnostic.TextReplacement(
      @diagnostic.TextRange::from_offsets(host_start, host_end),
      edit.replacement,
    ),
  )
}

///|
test "DiagnosticSet::concat and DiagnosticSet::project with linear and non-linear projections" {
  let local_id = @diagnostic.SourceId("local")
  let host_id = @diagnostic.SourceId("doc.md")
  let empty = @loom.DiagnosticSet::empty()
  let d1 = @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("test"),
    severity=Error,
    message="bad token",
    labels=[
      @diagnostic.DiagnosticLabel(
        Primary,
        @diagnostic.SourceSpan(
          local_id,
          @diagnostic.TextRange::from_offsets(1, 4),
        ),
        message="here",
      ),
    ],
    fixes=[
      @diagnostic.DiagnosticFix(
        local_id,
        title="single-line fix",
        applicability=Always,
        edits=[
          @diagnostic.TextReplacement(
            @diagnostic.TextRange::from_offsets(1, 4),
            "ok",
          ),
        ],
      ),
      @diagnostic.DiagnosticFix(
        local_id,
        title="multi-line unmappable fix",
        applicability=MaybeIncorrect,
        edits=[
          @diagnostic.TextReplacement(
            @diagnostic.TextRange::from_offsets(1, 4),
            "a\nb",
          ),
        ],
      ),
    ],
  )
  let set1 = @loom.DiagnosticSet([d1])
  assert_true(physical_equal(empty.concat(set1), set1))
  assert_true(physical_equal(set1.concat(empty), set1))
  assert_eq(set1.concat(set1).length(), 2)

  // Non-linear blockquote projection:
  // Host: "> ab\n> cd" (line 0 content at 2, line 1 content at 7)
  // Local: "ab\ncd" (line 0 at 0, line 1 at 3)
  let bq : BlockquoteTestProjection = {
    host_source: host_id,
    line_starts: [2, 7],
    local_line_starts: [0, 3],
  }
  let projected = set1.project(local_source=local_id, projection=bq)
  assert_eq(projected.length(), 1)
  let pd = projected.items()[0]
  assert_eq(pd.labels[0].span.source_id, host_id)
  assert_eq(pd.labels[0].span.range.start.value, 3)
  assert_eq(pd.labels[0].span.range.end.value, 8)
  // Multi-line fix was atomically dropped; single-line fix was projected.
  assert_eq(pd.fixes.length(), 1)
  assert_eq(pd.fixes[0].source_id, host_id)
  assert_eq(pd.fixes[0].edits[0].range.start.value, 3)
  assert_eq(pd.fixes[0].edits[0].range.end.value, 8)
}

///|
test "ProjectedSnapshot supports non-linear rendering and OffsetProjection-only syntax/shift_to" {
  let lang = anchored_test_lang()
  let host_id = @diagnostic.SourceId("host.dsl")
  let local_id = @diagnostic.SourceId("embedded")
  let host = "call(\"a @ b;\")"
  // Slice "a @ b;" starts at 6, ends at 12 (contains lexer error '@')
  let snap = lang.parse_slice(
    host,
    start=6,
    end=12,
    host_source_id=host_id,
    local_source_id=local_id,
  )
  assert_eq(snap.host_source_id(), host_id)
  assert_eq(snap.cst_node().text_len(), 6)
  let syn = snap.syntax()
  assert_eq(syn.start(), 6)
  assert_eq(syn.end(), 12)
  assert_true(!snap.diagnostics.is_empty())
  let diag = snap.diagnostics.items()[0]
  assert_eq(diag.labels[0].span.source_id, host_id)
  // '@' is at local offset 2 -> host offset 8
  assert_eq(diag.labels[0].span.range.start.value, 8)
  assert_eq(diag.labels[0].span.range.end.value, 9)
  // ProjectedSnapshot implements SourceResolver directly for host_source_id
  let rendered = snap.diagnostics.render(snap)
  assert_true(rendered.contains("host.dsl"))
  assert_true(rendered.contains("call(\"a @ b;\")"))

  // O(1) shift_to preserves physical_equal CstNode and re-projects idempotently from inner
  let shifted_host = "prefix_" + host
  let shifted = snap.shift_to(13, shifted_host)
  assert_true(physical_equal(shifted.cst_node(), snap.cst_node()))
  assert_eq(shifted.syntax().start(), 13)
  assert_eq(shifted.syntax().end(), 19)
  assert_eq(shifted.diagnostics.items()[0].labels[0].span.range.start.value, 15)
  // Shifting back produces identical offsets (zero drift)
  let shifted_back = shifted.shift_to(6, host)
  assert_eq(shifted_back, snap)

  // Int32 overflow guard on shift_to
  let overflow_result = try {
    let _ = snap.shift_to(2147483645, host)
    false
  } catch {
    @loom.Projection(
      @diagnostic.DiagnosticProjectionError::Build(
        @diagnostic.DiagnosticBuildError::TextOffsetOverflow(_, _),
      ),
    ) => true
    _ => false
  }
  assert_true(overflow_result)

  // Out-of-bounds host_source guard on shift_to
  let oob_shift = try {
    let _ = snap.shift_to(100, host)
    false
  } catch {
    @loom.InvalidSliceBounds(start=100, end=106, host_length=14) => true
    _ => false
  }
  assert_true(oob_shift)

  // HostSourceMismatch guard on shift_to when same-length slice differs
  let forged_host = "call(\"xxxxxx\")"
  let mismatch_shift = try {
    let _ = snap.shift_to(6, forged_host)
    false
  } catch {
    @loom.HostSourceMismatch => true
    _ => false
  }
  assert_true(mismatch_shift)
}

///|
test "Language::parse_slice validates empty slices, out-of-bounds, and UTF-16 surrogate boundaries" {
  let lang = anchored_test_lang()
  let host_id = @diagnostic.SourceId("host.txt")
  // Empty slice is valid
  let empty_snap = lang.parse_slice(
    "s(\"\")",
    start=3,
    end=3,
    host_source_id=host_id,
  )
  assert_eq(empty_snap.cst_node().text_len(), 0)
  assert_eq(empty_snap.syntax().start(), 3)
  assert_eq(empty_snap.syntax().end(), 3)

  // Out-of-bounds slice raises InvalidSliceBounds
  let oob = try {
    let _ = lang.parse_slice("abc", start=2, end=5)
    false
  } catch {
    @loom.InvalidSliceBounds(start=2, end=5, host_length=3) => true
    _ => false
  }
  assert_true(oob)

  // Emoji U+1F600 occupies 2 UTF-16 code units at [0, 2); slicing at offset 1 splits surrogate pair
  let emoji_host = "😀abc"
  let bad_utf16 = try {
    let _ = lang.parse_slice(emoji_host, start=1, end=4)
    false
  } catch {
    @loom.InvalidUtf16Boundary(offset=1) => true
    _ => false
  }
  assert_true(bad_utf16)
  // Slicing at offset 2 (after the emoji) succeeds
  let ok_utf16 = lang.parse_slice(
    emoji_host,
    start=2,
    end=5,
    host_source_id=host_id,
  )
  assert_eq(ok_utf16.syntax().start(), 2)
  assert_eq(ok_utf16.syntax().end(), 5)
}

///|
test "partition_host_changes: empty region bias matrix and project_range commutativity" {
  let host = "0123456789"
  let cs = @text_change.ChangeSet::insert(old_length=10, at=5, text="XYZ")
  let new_host = cs.apply(host)

  // (After, Before) default: empty region shifts past insertion
  assert_eq(
    @loom.partition_host_changes(cs, 5, 5),
    @loom.HostEditPlan::Shifted(new_start=8, new_end=8),
  )
  // (After, After): shifts past insertion
  assert_eq(
    @loom.partition_host_changes(cs, 5, 5, start_bias=After, end_bias=After),
    @loom.HostEditPlan::Shifted(new_start=8, new_end=8),
  )
  // (Before, Before): stays before insertion
  assert_eq(
    @loom.partition_host_changes(cs, 5, 5, start_bias=Before, end_bias=Before),
    @loom.HostEditPlan::Unchanged,
  )
  // (Before, After): expands empty region to contain insertion
  match
    @loom.partition_host_changes(cs, 5, 5, start_bias=Before, end_bias=After) {
    @loom.HostEditPlan::Interior(new_start=5, new_end=8, local_changes~) => {
      assert_eq(local_changes.apply(""), "XYZ")
      assert_eq(new_host[5:8].to_owned(), "XYZ")
    }
    other => fail("expected Interior, got \{@debug.to_string(other)}")
  }
}

///|
test "partition_host_changes: adjacent normalization trap, straddling, and multi-hunk commutativity" {
  // 1. Adjacent delete + insert normalized by text_change into Replace([1,3), "X")
  //    touches start=3 -> must surface TouchedStart rather than silently corrupting delimiter
  let adj_left = @text_change.ChangeSet::without_source(old_length=10, edits=[
    { start: 1, end: 3, text: "", },
    { start: 3, end: 3, text: "X", },
  ])
  assert_eq(
    @loom.partition_host_changes(adj_left, 3, 7, start_bias=Before),
    @loom.HostEditPlan::BoundaryInvalidated(
      @loom.BoundaryEvent::TouchedStart(edit_start=1, edit_end=3),
    ),
  )

  // 2. Adjacent right delete starting at end=7 -> TouchedEnd
  let adj_right = @text_change.ChangeSet::delete(old_length=10, start=7, end=9)
  assert_eq(
    @loom.partition_host_changes(adj_right, 3, 7),
    @loom.HostEditPlan::BoundaryInvalidated(
      @loom.BoundaryEvent::TouchedEnd(edit_start=7, edit_end=9),
    ),
  )

  // 3. Straddling start, end, and both (both pure delete and non-empty replace)
  let straddle_start = @text_change.ChangeSet::delete(
    old_length=10,
    start=2,
    end=5,
  )
  assert_eq(
    @loom.partition_host_changes(straddle_start, 3, 7),
    @loom.HostEditPlan::BoundaryInvalidated(
      @loom.BoundaryEvent::StraddledStart(edit_start=2, edit_end=5),
    ),
  )
  let straddle_end = @text_change.ChangeSet::replace(
    old_length=10,
    start=5,
    end=8,
    text="Z",
  )
  assert_eq(
    @loom.partition_host_changes(straddle_end, 3, 7),
    @loom.HostEditPlan::BoundaryInvalidated(
      @loom.BoundaryEvent::StraddledEnd(edit_start=5, edit_end=8),
    ),
  )
  let straddle_both = @text_change.ChangeSet::delete(
    old_length=10,
    start=2,
    end=8,
  )
  assert_eq(
    @loom.partition_host_changes(straddle_both, 3, 7),
    @loom.HostEditPlan::BoundaryInvalidated(
      @loom.BoundaryEvent::StraddledBoth(edit_start=2, edit_end=8),
    ),
  )

  // 4. Simultaneous prefix + interior + suffix multi-hunk transaction
  let host = "0123456789abcdefghij0123456789"
  // Embedded region [10, 20) = "abcdefghij"
  let multi = @text_change.ChangeSet::without_source(old_length=30, edits=[
    { start: 0, end: 2, text: "ABCDE", }, // prefix delta = +3
    { start: 12, end: 15, text: "X", }, // interior delta = -2
    { start: 25, end: 28, text: "!", }, // suffix (ignored)
  ])
  let new_host = multi.apply(host)
  match @loom.partition_host_changes(multi, 10, 20) {
    @loom.HostEditPlan::Interior(new_start=13, new_end=21, local_changes~) => {
      assert_eq(local_changes.apply("abcdefghij"), new_host[13:21].to_owned())
      assert_eq(local_changes.apply("abcdefghij"), "abXfghij")
    }
    other => fail("expected Interior, got \{@debug.to_string(other)}")
  }
}

///|
test "AnchoredParser: O(1) shift/unchanged physical_equal, multi-hunk reuse_count > 0, and reanchor" {
  let lang = anchored_test_lang()
  let host_id = @diagnostic.SourceId("main.dsl")
  let local_id = @diagnostic.SourceId("mini")
  let host0 = "let x = \"a; b; c; d; e; f;\"; let y = 1;"
  // Embedded slice "a; b; c; d; e; f;" is at [9, 26)
  let anchor = @loom.AnchoredParser(
    host0,
    lang,
    start=9,
    end=26,
    host_source_id=host_id,
    local_source_id=local_id,
  )
  // projection() is infallible
  assert_eq(anchor.projection().base_offset.value, 9)
  let snap0 = anchor.snapshot(host0)
  assert_eq(snap0.syntax().start(), 9)
  assert_eq(snap0.syntax().end(), 26)

  // 1. Suffix edit -> Unchanged with physical_equal CstNode
  let cs1 = @text_change.ChangeSet::replace(
    old_length=host0.length(),
    start=37,
    end=38,
    text="999",
  )
  let host1 = cs1.apply(host0)
  match anchor.apply_host_changes(cs1, host1) {
    @loom.HostEditOutcome::Unchanged(snap1) => {
      assert_true(physical_equal(snap1.cst_node(), snap0.cst_node()))
      assert_eq(anchor.start(), 9)
      assert_eq(anchor.end(), 26)
    }
    other => fail("expected Unchanged, got \{@debug.to_string(other)}")
  }

  // 2. Prefix edit -> Shifted with physical_equal CstNode
  let cs2 = @text_change.ChangeSet::insert(
    old_length=host1.length(),
    at=0,
    text="/* hdr */ ",
  )
  let host2 = cs2.apply(host1)
  match anchor.apply_host_changes(cs2, host2) {
    @loom.HostEditOutcome::Shifted(snap2) => {
      assert_true(physical_equal(snap2.cst_node(), snap0.cst_node()))
      assert_eq(snap2.syntax().start(), 19)
      assert_eq(snap2.syntax().end(), 36)
    }
    other => fail("expected Shifted, got \{@debug.to_string(other)}")
  }

  // 3. Simultaneous prefix + interior + suffix edit -> Reparsed with reuse_count > 0
  let cs3 = @text_change.ChangeSet::without_source(old_length=host2.length(), edits=[
    { start: 0, end: 2, text: "//", }, // prefix
    { start: 22, end: 23, text: "bb", }, // interior ('b' -> 'bb')
    { start: host2.length() - 2, end: host2.length() - 1, text: "!", }, // suffix
  ])
  let host3 = cs3.apply(host2)
  let pre_reanchor_cst = match anchor.apply_host_changes(cs3, host3) {
    @loom.HostEditOutcome::Reparsed(snap3) => {
      assert_true(snap3.inner.reuse_count > 0)
      assert_eq(snap3.syntax().start(), 19)
      assert_eq(snap3.syntax().end(), 37)
      assert_eq(snap3.inner.source, "a; bb; c; d; e; f;")
      snap3.cst_node()
    }
    other => fail("expected Reparsed, got \{@debug.to_string(other)}")
  }

  // 4. Delimiter deletion -> BoundaryInvalidated(TouchedStart) -> sticky AlreadyInvalidated -> reanchor
  let rev_before_inv = anchor.host_revision()
  let cs4 = @text_change.ChangeSet::delete(
    old_length=host3.length(),
    start=18,
    end=19,
  )
  let host4 = cs4.apply(host3)
  match anchor.apply_host_changes(cs4, host4) {
    @loom.HostEditOutcome::BoundaryInvalidated(
      @loom.BoundaryEvent::TouchedStart(edit_start=18, edit_end=19),
    ) => {
      assert_true(anchor.is_invalidated())
      assert_eq(anchor.host_revision(), rev_before_inv + 1)
    }
    other =>
      fail(
        "expected BoundaryInvalidated(TouchedStart), got \{@debug.to_string(other)}",
      )
  }
  // Subsequent edits stay sticky AlreadyInvalidated without re-bumping host_revision
  let cs5 = @text_change.ChangeSet::insert(
    old_length=host4.length(),
    at=18,
    text="\"",
  )
  let host5 = cs5.apply(host4)
  match anchor.apply_host_changes(cs5, host5) {
    @loom.HostEditOutcome::BoundaryInvalidated(
      @loom.BoundaryEvent::AlreadyInvalidated,
    ) => {
      assert_true(anchor.is_invalidated())
      assert_eq(anchor.host_revision(), rev_before_inv + 1)
    }
    other => fail("expected AlreadyInvalidated, got \{@debug.to_string(other)}")
  }
  // snapshot() MUST reject invalidated anchors
  let snap_while_invalidated = try {
    let _ = anchor.snapshot(host3)
    false
  } catch {
    @loom.Invalidated => true
    _ => false
  }
  assert_true(snap_while_invalidated)
  // Reanchor to the restored slice (identical local text -> physical_equal CST reuse!)
  let reanchored = anchor.reanchor(host5, start=19, end=37)
  assert_true(!anchor.is_invalidated())
  assert_true(physical_equal(reanchored.cst_node(), pre_reanchor_cst))
  assert_eq(reanchored.syntax().start(), 19)
  assert_eq(reanchored.syntax().end(), 37)
}

///|
test "AnchoredDraft: atomic two-phase rollback, invalidation staleness, SourceResolver, and mismatch guards" {
  let lang = anchored_test_lang()
  let host_id = @diagnostic.SourceId("multi.dsl")
  let host0 = "a(\"x; y;\") + b(\"p; q;\")"
  // Region 1: "x; y;" at [3, 8); Region 2: "p; q;" at [16, 21)
  let r1 = @loom.AnchoredParser(
    host0,
    lang,
    start=3,
    end=8,
    host_source_id=host_id,
  )
  let r2 = @loom.AnchoredParser(
    host0,
    lang,
    start=16,
    end=21,
    host_source_id=host_id,
  )

  // Transaction modifies inside region 1 AND straddles region 2's opening quote
  let bad_tx = @text_change.ChangeSet::without_source(
    old_length=host0.length(),
    edits=[
      { start: 3, end: 4, text: "x@", },
      { start: 15, end: 17, text: "Z", },
    ],
  )
  let bad_host = bad_tx.apply(host0)
  let d1 = r1.draft_host_changes(bad_tx, bad_host)
  let d2 = r2.draft_host_changes(bad_tx, bad_host)
  // Region 1 staged Reparsed (can render diagnostics via AnchoredDraft SourceResolver!),
  // Region 2 staged BoundaryInvalidated -> abort without committing d1!
  match (d1, d2) {
    (
      @loom.HostEditOutcome::Reparsed(draft1),
      @loom.HostEditOutcome::BoundaryInvalidated(
        @loom.BoundaryEvent::StraddledStart(edit_start=15, edit_end=17),
      ),
    ) => {
      let rendered = draft1.snapshot.diagnostics.render(draft1)
      assert_true(rendered.contains("multi.dsl"))
      // Neither anchor mutated!
      assert_eq(r1.host_revision(), 0)
      assert_eq(r1.start(), 3)
      assert_eq(r1.end(), 8)
      assert_eq(r1.snapshot(host0).inner.source, "x; y;")
      assert_eq(r2.host_revision(), 0)
      assert_true(!r2.is_invalidated())
    }
    _ => fail("expected Reparsed + BoundaryInvalidated")
  }

  // Adversarial regression: a staged draft MUST become stale if apply_host_changes invalidates the anchor
  let shift_tx = @text_change.ChangeSet::insert(
    old_length=host0.length(),
    at=0,
    text="  ",
  )
  let host1 = shift_tx.apply(host0)
  let staged = match r2.draft_host_changes(shift_tx, host1) {
    @loom.HostEditOutcome::Shifted(d) => d
    _ => fail("expected Shifted draft")
  }
  let inv_tx = @text_change.ChangeSet::delete(
    old_length=host0.length(),
    start=15,
    end=16,
  )
  let inv_host = inv_tx.apply(host0)
  match r2.apply_host_changes(inv_tx, inv_host) {
    @loom.HostEditOutcome::BoundaryInvalidated(
      @loom.BoundaryEvent::TouchedStart(edit_start=15, edit_end=16),
    ) => assert_true(r2.is_invalidated())
    _ => fail("expected TouchedStart")
  }
  let ensure_stale = try {
    staged.ensure_fresh()
    false
  } catch {
    @loom.StaleDraft(base_revision=0, current_revision=1) => true
    _ => false
  }
  assert_true(ensure_stale)
  let commit_stale = try {
    let _ = staged.commit()
    false
  } catch {
    @loom.StaleDraft(base_revision=0, current_revision=1) => true
    _ => false
  }
  assert_true(commit_stale)

  // Valid shift-only draft on r1: commit succeeds once, double-commit raises StaleDraft
  match r1.draft_host_changes(shift_tx, host1) {
    @loom.HostEditOutcome::Shifted(draft) => {
      draft.ensure_fresh()
      let committed = draft.commit()
      assert_eq(committed.syntax().start(), 5)
      assert_eq(r1.host_revision(), 1)
      let double_commit_failed = try {
        let _ = draft.commit()
        false
      } catch {
        @loom.StaleDraft(base_revision=0, current_revision=1) => true
        _ => false
      }
      assert_true(double_commit_failed)
    }
    _ => fail("expected Shifted draft")
  }

  // HostLengthMismatch raises without mutating anchor
  let wrong_len_cs = @text_change.ChangeSet::insert(
    old_length=99,
    at=0,
    text="a",
  )
  let mismatch = try {
    let _ = r1.draft_host_changes(wrong_len_cs, host1)
    false
  } catch {
    @loom.HostLengthMismatch(expected=25, actual=99) => true
    _ => false
  }
  assert_true(mismatch)

  // Same-length forged host_source raises HostSourceMismatch on snapshot() and draft_host_changes()
  let forged_host1 = "  a(\"ZZZZZ\") + b(\"p; q;\")"
  assert_eq(forged_host1.length(), host1.length())
  let snap_mismatch = try {
    let _ = r1.snapshot(forged_host1)
    false
  } catch {
    @loom.HostSourceMismatch => true
    _ => false
  }
  assert_true(snap_mismatch)
  let noop_cs = @text_change.ChangeSet::empty(host1.length())
  let draft_mismatch = try {
    let _ = r1.draft_host_changes(noop_cs, forged_host1)
    false
  } catch {
    @loom.HostSourceMismatch => true
    _ => false
  }
  assert_true(draft_mismatch)

  // Interior UTF-16 surrogate split raises InvalidUtf16Boundary with host offset
  let emoji_host = "s(\"a😀b\")"
  let emoji_anchor = @loom.AnchoredParser(
    emoji_host,
    lang,
    start=3,
    end=7,
    host_source_id=host_id,
  )
  // '😀' is at host [4, 6); inserting at host offset 5 splits the surrogate pair
  let split_cs = @text_change.ChangeSet::insert(
    old_length=emoji_host.length(),
    at=5,
    text="x",
  )
  let fake_new_host = "s(\"a😀xb\")"
  let interior_utf16_err = try {
    let _ = emoji_anchor.draft_host_changes(split_cs, fake_new_host)
    false
  } catch {
    @loom.InvalidUtf16Boundary(offset=5) => true
    _ => false
  }
  assert_true(interior_utf16_err)
}

///|
test "AnchoredParser #1103 history equivalence across mixed multi-edit transactions" {
  let lang = anchored_test_lang()
  let host_id = @diagnostic.SourceId("history.dsl")
  let local_id = @diagnostic.SourceId("embedded")
  let mut host = "fn f() { s(\"a; b; c; d;\"); }"
  let mut start = 12
  let mut end = 23
  let anchor = @loom.AnchoredParser(
    host,
    lang,
    start~,
    end~,
    host_source_id=host_id,
    local_source_id=local_id,
  )

  // Step 1: prefix emoji insert (+2 UTF-16 code units)
  let cs1 = @text_change.ChangeSet::insert(
    old_length=host.length(),
    at=0,
    text="😀",
  )
  host = cs1.apply(host)
  start += 2
  end += 2
  let _ = anchor.apply_host_changes(cs1, host)

  // Step 2: simultaneous prefix + interior + suffix edit
  let cs2 = @text_change.ChangeSet::without_source(old_length=host.length(), edits=[
    { start: 2, end: 4, text: "pub fn", }, // +4
    { start: start + 3, end: start + 4, text: "bb; @", }, // +4, adds error '@'
    { start: host.length() - 1, end: host.length(), text: ";;}", }, // suffix
  ])
  host = cs2.apply(host)
  start += 4
  end += 8
  let _ = anchor.apply_host_changes(cs2, host)

  // Step 3: interior error repair + suffix delete
  let cs3 = @text_change.ChangeSet::without_source(old_length=host.length(), edits=[
    { start: start + 7, end: start + 8, text: "z", }, // fix '@' -> 'z'
    { start: host.length() - 3, end: host.length() - 1, text: "", },
  ])
  host = cs3.apply(host)
  let _ = anchor.apply_host_changes(cs3, host)

  // Step 4: boundary straddle (replace opening quote + 'a') followed by reanchor
  let cs4 = @text_change.ChangeSet::replace(
    old_length=host.length(),
    start=start - 1,
    end=start + 1,
    text="\"aa",
  )
  host = cs4.apply(host)
  end += 1
  match anchor.apply_host_changes(cs4, host) {
    @loom.HostEditOutcome::BoundaryInvalidated(
      @loom.BoundaryEvent::StraddledStart(_),
    ) => ()
    other => fail("expected StraddledStart, got \{@debug.to_string(other)}")
  }
  let inc_snap = anchor.reanchor(host, start~, end~)

  // Step 5: final interior insert at end using end_bias=After
  let cs5 = @text_change.ChangeSet::insert(
    old_length=host.length(),
    at=end,
    text=" e;",
  )
  host = cs5.apply(host)
  end += 3
  let final_inc = match anchor.apply_host_changes(cs5, host, end_bias=After) {
    @loom.HostEditOutcome::Reparsed(s) => s
    other => fail("expected Reparsed, got \{@debug.to_string(other)}")
  }

  // Compare incremental final state against fresh parse_slice(final host)
  let fresh = lang.parse_slice(
    host,
    start~,
    end~,
    host_source_id=host_id,
    local_source_id=local_id,
  )
  assert_eq(
    inc_snap.cst_node().text().length() + 3,
    fresh.cst_node().text_len(),
  )
  assert_eq(final_inc.cst_node(), fresh.cst_node())
  assert_eq(final_inc.syntax(), fresh.syntax())
  assert_eq(final_inc.diagnostics, fresh.diagnostics)
  assert_eq(
    final_inc.diagnostics.render(final_inc),
    fresh.diagnostics.render(fresh),
  )
}

///|
test "Review regressions: invalidated snapshot, empty-slice UTF-16 boundary, and ProjectedSnapshot constructors" {
  let lang = anchored_test_lang()

  // 1. Delimiter replacement invalidates anchor; snapshot() with same-length host must raise Invalidated
  let a1 = @loom.AnchoredParser("[a;]", lang, start=1, end=3)
  let cs = @text_change.ChangeSet::replace(
    old_length=4,
    start=0,
    end=1,
    text="!",
  )
  let h1 = cs.apply("[a;]")
  match a1.apply_host_changes(cs, h1) {
    @loom.HostEditOutcome::BoundaryInvalidated(
      @loom.BoundaryEvent::TouchedStart(edit_start=0, edit_end=1),
    ) => assert_true(a1.is_invalidated())
    other => fail("expected TouchedStart, got \{@debug.to_string(other)}")
  }
  let inv_snap = try {
    let _ = a1.snapshot(h1)
    false
  } catch {
    @loom.Invalidated => true
    _ => false
  }
  assert_true(inv_snap)

  // 2. Empty region [1, 1) on "ab" rejected by snapshot("😀") because offset 1 splits surrogate pair
  let a2 = @loom.AnchoredParser("ab", lang, start=1, end=1)
  let bad_empty_utf16 = try {
    let _ = a2.snapshot("😀")
    false
  } catch {
    @loom.InvalidUtf16Boundary(offset=1) => true
    _ => false
  }
  assert_true(bad_empty_utf16)

  // 3. ProjectedSnapshot public constructor enforces host bounds, UTF-16 boundaries,
  //    AND exact source correspondence at construction time (for both linear & non-linear projections)
  let s = lang.parse_slice(
    "[a @ b;]",
    start=1,
    end=7,
    host_source_id=@diagnostic.SourceId("host.dsl"),
  )
  let oob_ctor = try {
    let _ = @loom.ProjectedSnapshot(s.inner, "x", s.projection)
    false
  } catch {
    @loom.InvalidSliceBounds(start=1, end=7, host_length=1) => true
    _ => false
  }
  assert_true(oob_ctor)

  // Exact review repro: same-length host with different text MUST fail at construction
  // so stale diagnostics can never be rendered against the wrong host document
  let wrong_host_ctor = try {
    let _ = @loom.ProjectedSnapshot(s.inner, "[a x b;]", s.projection)
    false
  } catch {
    @loom.HostSourceMismatch => true
    _ => false
  }
  assert_true(wrong_host_ctor)

  // Valid construction succeeds and syntax() is infallible O(1)
  let ok_snap = @loom.ProjectedSnapshot(s.inner, "[a @ b;]", s.projection)
  assert_eq(ok_snap.syntax().start(), 1)
  assert_eq(ok_snap.syntax().end(), 7)

  // Non-linear TextProjection::verify_source also rejects mismatched host at construction
  let bq_inner = lang.parse_once("a;\nb;")
  let bq : BlockquoteTestProjection = {
    host_source: @diagnostic.SourceId("quote.md"),
    line_starts: [2, 7],
    local_line_starts: [0, 3],
  }
  let ok_bq = @loom.ProjectedSnapshot(bq_inner, "> a;\n> b;", bq)
  assert_eq(ok_bq.host_source_id(), @diagnostic.SourceId("quote.md"))
  let bad_bq = try {
    let _ = @loom.ProjectedSnapshot(bq_inner, "> a;\n> z;", bq)
    false
  } catch {
    @loom.HostSourceMismatch => true
    _ => false
  }
  assert_true(bad_bq)
}

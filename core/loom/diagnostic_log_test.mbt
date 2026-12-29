///|
struct CustomSpan {
  start : Int32
  end : Int32
}

///|
impl @loom.Spanned for CustomSpan with fn offsets(self) {
  (self.start, self.end)
}

///|
fn make_test_diag(
  source_id : @diagnostic.SourceId,
  start : Int32,
  end : Int32,
  message : String,
  severity~ : @diagnostic.DiagnosticSeverity = Error,
) -> @diagnostic.Diagnostic {
  let range = try! @diagnostic.TextRange::from_offsets(start, end)
  let label = @diagnostic.DiagnosticLabel(
    Primary,
    @diagnostic.SourceSpan(source_id, range),
    message~,
  )
  @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("test"),
    severity~,
    message~,
    labels=[label],
  )
}

///|
fn iter_count_diags(iter : Iter[@diagnostic.Diagnostic]) -> Int32 {
  let mut count : Int32 = 0
  for _ in iter {
    count += 1
  }
  count
}

///|
test "Spanned unifies SyntaxNode, SyntaxToken, SyntaxElement, CardinalityError, TextRange, and custom types" {
  let source_id = @diagnostic.SourceId("spanned.min")
  let snap = anchored_test_lang().parse_once("a b;", source_id~)
  let root = snap.syntax
  let first_stmt = root.children().to_array()[0]
  let first_tok = first_stmt.elements().to_array()[0]
  let range = try! @diagnostic.TextRange::from_offsets(1, 3)
  let card_err = @seam.CardinalityError(
    message="expected one",
    node_kind=@seam.RawKind(1),
    target_kind=@seam.RawKind(2),
    element_kind=Child,
    expected=ExactlyOne,
    actual=0,
    start=0,
    end=2,
  )
  let custom : CustomSpan = { start: 2, end: 4, }

  assert_eq(
    (try! @loom.span(source_id, first_stmt)).range,
    try! @diagnostic.TextRange::from_offsets(
      first_stmt.start(),
      first_stmt.end(),
    ),
  )
  match first_tok {
    Token(t) => {
      assert_eq(
        (try! @loom.span(source_id, first_tok)).range,
        try! @diagnostic.TextRange::from_offsets(t.start(), t.end()),
      )
      assert_eq(
        (try! @loom.span(source_id, t)).range,
        try! @diagnostic.TextRange::from_offsets(t.start(), t.end()),
      )
    }
    Node(n) => {
      assert_eq(
        (try! @loom.span(source_id, first_tok)).range,
        try! @diagnostic.TextRange::from_offsets(n.start(), n.end()),
      )
      assert_eq(
        (try! @loom.span(source_id, n)).range,
        try! @diagnostic.TextRange::from_offsets(n.start(), n.end()),
      )
    }
  }
  assert_eq((try! @loom.span(source_id, range)).range, range)
  assert_eq(
    (try! @loom.span(source_id, card_err)).range,
    try! @diagnostic.TextRange::from_offsets(0, 2),
  )
  assert_eq(
    (try! @loom.span(source_id, custom)).range,
    try! @diagnostic.TextRange::from_offsets(2, 4),
  )
}

///|
test "from_cardinality builds diagnostic and rejects invalid offsets" {
  let source_id = @diagnostic.SourceId("card.min")
  let ok_err = @seam.CardinalityError(
    message="missing argument",
    node_kind=@seam.RawKind(1),
    target_kind=@seam.RawKind(2),
    element_kind=Child,
    expected=ExactlyOne,
    actual=0,
    start=1,
    end=4,
  )
  let diag = try! @loom.from_cardinality(
    source_id,
    ok_err,
    origin="moondsp",
    severity=Warning,
    code=@diagnostic.DiagnosticCode("E100"),
    label_message="add an argument here",
  )
  assert_eq(diag.origin, @diagnostic.DiagnosticOrigin("moondsp"))
  assert_eq(diag.severity, Warning)
  assert_eq(diag.code, Some(@diagnostic.DiagnosticCode("E100")))
  assert_eq(diag.message, "missing argument")
  assert_eq(diag.labels.length(), 1)
  assert_eq(diag.labels[0].message, Some("add an argument here"))
  assert_eq(
    diag.labels[0].span.range,
    try! @diagnostic.TextRange::from_offsets(1, 4),
  )

  let bad_err = @seam.CardinalityError(
    message="bad range",
    node_kind=@seam.RawKind(1),
    target_kind=@seam.RawKind(2),
    element_kind=Child,
    expected=ExactlyOne,
    actual=0,
    start=5,
    end=2,
  )
  let failed = try {
    ignore(@loom.from_cardinality(source_id, bad_err))
    false
  } catch {
    InvalidTextRange(5, 2) => true
    _ => false
  }
  assert_true(failed)
}

///|
test "DiagnosticSet add, Add operator, Default, join, from_iter, and rebase coexist cleanly" {
  let source_id = @diagnostic.SourceId("ops.min")
  let d1 = make_test_diag(source_id, 0, 1, "one")
  let d2 = make_test_diag(source_id, 2, 3, "two", severity=Warning)
  let d3 = make_test_diag(source_id, 4, 5, "three")

  let empty : @loom.DiagnosticSet = Default::default()
  assert_true(empty.is_empty())

  // Inherent `add(Diagnostic)` and `Add` trait `+` coexist without collision.
  let s1 = empty.add(d1)
  let s2 = @loom.DiagnosticSet([d2])
  let combined = s1 + s2
  let extended = combined.add(d3)
  assert_eq(extended.length(), 3)
  assert_eq(extended.items()[0].message, "one")
  assert_eq(extended.items()[1].message, "two")
  assert_eq(extended.items()[2].message, "three")

  // `join` zero-alloc fast paths and multi-set merge
  assert_true(@loom.DiagnosticSet::join([]).is_empty())
  assert_true(@loom.DiagnosticSet::join([empty, empty]).is_empty())
  assert_eq(@loom.DiagnosticSet::join([empty, s1, empty]), s1)
  assert_eq(
    @loom.DiagnosticSet::join([s1, empty, s2, @loom.DiagnosticSet([d3])]),
    extended,
  )

  // `from_iter` pipeline
  let errors_only = extended.iter().filter(fn(d) { d.severity == Error })
    |> @loom.DiagnosticSet::from_iter
  assert_eq(errors_only.length(), 2)
  assert_eq(errors_only.items()[0].message, "one")
  assert_eq(errors_only.items()[1].message, "three")

  // `rebase` moves offsets and is a no-op for zero offset
  assert_eq(try! extended.rebase(source_id~, by=0), extended)
  let rebased = try! extended.rebase(source_id~, by=10)
  assert_eq(
    rebased.items()[0].labels[0].span.range,
    try! @diagnostic.TextRange::from_offsets(10, 11),
  )
  assert_eq(
    rebased.items()[2].labels[0].span.range,
    try! @diagnostic.TextRange::from_offsets(14, 15),
  )
}

///|
test "DiagnosticLog supports cascade, heterogeneous also labels, capture, and strict build errors" {
  let source_id = @diagnostic.SourceId("log.min")
  let snap = anchored_test_lang().parse_once("a b;", source_id~)
  let root = snap.syntax
  let first_stmt = root.children().to_array()[0]
  let first_elem = first_stmt.elements().to_array()[0]
  let custom : CustomSpan = { start: 0, end: 1, }

  let log = @loom.DiagnosticLog::from(snap, origin="moondsp")
  assert_true(log.is_empty())

  try! ignore(
    log
    ..error(first_stmt, "first error", also=[
      (first_elem, "secondary token"),
      (custom, "custom"),
    ])
    ..warning(first_elem, "gain exceeds 1.0"),
  )
  assert_eq(log.length(), 2)
  assert_eq(iter_count_diags(log.iter()), 2)

  // `capture` records CardinalityError as Error and returns None
  let captured : Int32? = try! log.capture(fn() raise @seam.CardinalityError {
    raise @seam.CardinalityError(
      message="expected child",
      node_kind=@seam.RawKind(1),
      target_kind=@seam.RawKind(2),
      element_kind=Child,
      expected=ExactlyOne,
      actual=0,
      start=0,
      end=2,
    )
  })
  assert_eq(captured, None)
  assert_eq(log.length(), 3)

  // Invalid custom primary range raises DiagnosticBuildError without mutating the log.
  let bad_log = @loom.DiagnosticLog(source_id~, origin="moondsp")
  let bad_span : CustomSpan = { start: 5, end: 1, }
  let primary_rejected = try {
    bad_log.warning(bad_span, "bad primary")
    false
  } catch {
    InvalidTextRange(5, 1) => true
    _ => false
  }
  assert_true(primary_rejected)
  assert_true(bad_log.is_empty())

  // Invalid `also` label also raises DiagnosticBuildError without mutating the log.
  let also_rejected = try {
    bad_log.error(custom, "bad secondary", also=[(bad_span, "nope")])
    false
  } catch {
    InvalidTextRange(5, 1) => true
    _ => false
  }
  assert_true(also_rejected)
  assert_true(bad_log.is_empty())

  // Invalid CardinalityError range inside `capture` also raises DiagnosticBuildError.
  let capture_rejected = try {
    let _ : Int32? = bad_log.capture(fn() raise @seam.CardinalityError {
      raise @seam.CardinalityError(
        message="bad range",
        node_kind=@seam.RawKind(1),
        target_kind=@seam.RawKind(2),
        element_kind=Child,
        expected=ExactlyOne,
        actual=0,
        start=4,
        end=1,
      )
    })
    false
  } catch {
    InvalidTextRange(4, 1) => true
    _ => false
  }
  assert_true(capture_rejected)
  assert_true(bad_log.is_empty())

  // `finish` returns an immutable snapshot unaffected by later pushes.
  let finished = log.finish()
  assert_eq(finished.items()[0].labels.length(), 3)
  try! log.warning(custom, "after finish")
  assert_eq(finished.length(), 3)
  assert_eq(log.length(), 4)
}

///|
test "ParseSnapshot::collect supports both non-raising and raising closures via raise?" {
  let source_id = @diagnostic.SourceId("collect.min")
  let snap = anchored_test_lang().parse_once("a b;", source_id~)

  // Non-raising closure requires no `try`
  let (value, diags) = snap.collect(origin="moondsp", fn(log) {
    log.push(make_test_diag(source_id, 0, 1, "check style", severity=Warning))
    42
  })
  assert_eq(value, 42)
  assert_eq(diags.length(), 1)

  // Raising closure propagates cleanly
  let raised = try {
    let _ : (Int32, @loom.DiagnosticSet) = snap.collect(origin="moondsp", log => {
      log.warning(snap.syntax, "check style")
      42
    })
    true
  } catch {
    _ => false
  }
  assert_true(raised)
}

///|
test "ProjectedSnapshot::collect composes host syntax, local parse, and lowering diagnostics" {
  let host_source = "prefix [a @ b;] suffix"
  let host_id = @diagnostic.SourceId("host.dsl")
  let local_id = @diagnostic.SourceId("mini.dsl")
  let projected = try! anchored_test_lang().parse_slice(
    host_source,
    start=8,
    end=14,
    host_source_id=host_id,
    local_source_id=local_id,
  )
  let local_parse_count = projected.diagnostics.length()
  assert_true(local_parse_count >= 1)

  let (ir_count, all_diags) = try! projected.collect(origin="moondsp", (
    local_root,
    log,
  ) => {
    log.warning(local_root, "embedded warning")
    local_root.children().count()
  })
  assert_true(ir_count >= 1)
  assert_eq(all_diags.length(), local_parse_count + 1)

  let last = all_diags.items()[all_diags.length() - 1]
  assert_eq(last.labels[0].span.source_id, host_id)
  assert_eq(
    last.labels[0].span.range,
    try! @diagnostic.TextRange::from_offsets(8, 14),
  )

  let rendered = try! all_diags.render(projected)
  assert_true(rendered.contains("embedded warning"))
  assert_true(rendered.contains("host.dsl"))
}

///|
test "CstFold memoized path preserves and rebases cached subtree diagnostics with DiagnosticSet::rebase and +" {
  let source_id = @diagnostic.SourceId("fold.min")
  let folder : @loom.CstFold[(Int32, @loom.DiagnosticSet)] = @loom.CstFold(fn(
    node,
    recurse,
  ) {
    let mut diags : @loom.DiagnosticSet = Default::default()
    let mut count : Int32 = 1
    let mut offset : Int32 = 0
    for elem in node.elements() {
      match elem {
        Node(child) => {
          let (child_count, child_diags) = recurse(child)
          count += child_count
          diags = diags + (try! child_diags.rebase(source_id~, by=offset))
        }
        Token(tok) =>
          if tok.text() == "@" {
            diags = diags.add(
              make_test_diag(
                source_id,
                offset,
                offset + tok.text_len(),
                "bad @",
              ),
            )
          }
      }
      offset += elem.text_len()
    }
    (count, diags)
  })

  let p = @loom.Parser("a @;", anchored_test_lang(), source_id~)
  let s1 = p.snapshot()
  let (_, d1) = folder.fold(s1.syntax.cst_node())
  assert_eq(d1.length(), 1)
  assert_eq(
    d1.items()[0].labels[0].span.range,
    try! @diagnostic.TextRange::from_offsets(2, 3),
  )

  // Prepend 4 chars: cached subtree diagnostic shifts from [2, 3) to [6, 7).
  let s2 = try! p.apply_changes(
    try! @text_change.ChangeSet::insert(old_length=4, at=0, text="x x "),
  )
  let (_, d2) = folder.fold(s2.syntax.cst_node())
  assert_eq(d2.length(), 1)
  assert_eq(
    d2.items()[0].labels[0].span.range,
    try! @diagnostic.TextRange::from_offsets(6, 7),
  )
}

///|
test "DiagnosticSet::rebase moves DiagnosticFix edits alongside labels" {
  let source_id = @diagnostic.SourceId("fix.min")
  let fix = try! @diagnostic.DiagnosticFix(
    source_id,
    title="replace a with b",
    applicability=Always,
    edits=[
      @diagnostic.TextReplacement(
        try! @diagnostic.TextRange::from_offsets(0, 1),
        "b",
      ),
    ],
  )
  let diag = @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("test"),
    severity=Error,
    message="replace a with b",
    labels=[
      @diagnostic.DiagnosticLabel(
        Primary,
        @diagnostic.SourceSpan(
          source_id,
          try! @diagnostic.TextRange::from_offsets(0, 1),
        ),
        message="here",
      ),
    ],
    fixes=[fix],
  )
  let rebased = try! @loom.DiagnosticSet([diag]).rebase(source_id~, by=2)
  let moved = rebased.items()[0]
  assert_eq(
    moved.labels[0].span.range,
    try! @diagnostic.TextRange::from_offsets(2, 3),
  )
  assert_eq(
    moved.fixes[0].edits[0].range,
    try! @diagnostic.TextRange::from_offsets(2, 3),
  )
  assert_eq(try! moved.fixes[0].apply(source_id, "xxa"), "xxb")
}

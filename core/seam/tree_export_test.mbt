///|
#derive(@debug.Debug)
priv enum ExportTestKind {
  Root
  Object
  LBrace
  RBrace
  Key
  Whitespace
  ErrorNode
  NegativeKind
  OverflowKind
}

///|
impl Show for ExportTestKind with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
impl @seam.ToRawKind for ExportTestKind with fn to_raw(self) {
  match self {
    Root => @seam.RawKind(0)
    Object => @seam.RawKind(1)
    LBrace => @seam.RawKind(2)
    RBrace => @seam.RawKind(3)
    Key => @seam.RawKind(4)
    Whitespace => @seam.RawKind(5)
    ErrorNode => @seam.RawKind(6)
    NegativeKind => @seam.RawKind(-1)
    OverflowKind => @seam.RawKind(2147483647)
  }
}

///|
fn test_policy() -> @seam.SyntaxPolicy {
  @seam.SyntaxPolicy(
    trivia_kinds=[@seam.ToRawKind::to_raw(ExportTestKind::Whitespace)],
    error_kinds=[@seam.ToRawKind::to_raw(ExportTestKind::ErrorNode)],
  )
}

///|
/// Iteratively verify every 4-tuple and interior node invariant in `flat`:
/// - every 4-tuple has valid `type_id` (`1..=node_count`), span, and `size`
/// - every child's span is contained within its parent's span
/// - sibling spans are in non-decreasing source order
/// - every interior node's `size` equals `4 + sum(child.size)`
fn assert_valid_flat_tree(
  flat : @seam.FlatTree,
  node_count : Int32,
) -> Unit raise {
  let buf = flat.buffer
  assert_eq(buf.length() % 4, 0)
  assert_true(flat.top_id >= 1 && flat.top_id <= node_count)
  // Stack of (slice_start, slice_end, parent_start, parent_end)
  let work : Array[(Int32, Int32, Int32, Int32)] = [
    (0, buf.length(), 0, flat.length),
  ]
  let mut visited_tuples : Int32 = 0
  while !work.is_empty() {
    let (slice_start, slice_end, parent_start, parent_end) = work.pop().unwrap()
    let mut i = slice_end - 4
    let mut next_sibling_start = parent_end
    while i >= slice_start {
      let type_id = buf[i]
      let start = buf[i + 1]
      let end = buf[i + 2]
      let size = buf[i + 3]
      visited_tuples = visited_tuples + 1
      assert_true(type_id >= 1 && type_id <= node_count)
      assert_true(parent_start <= start && start <= end && end <= parent_end)
      assert_true(end <= next_sibling_start)
      assert_true(size >= 4 && size % 4 == 0)
      let child_slice_start = i + 4 - size
      assert_true(child_slice_start >= slice_start)
      if size > 4 {
        work.push((child_slice_start, i, start, end))
      }
      next_sibling_start = start
      i = child_slice_start - 4
    }
    assert_eq(i, slice_start - 4)
  }
  assert_eq(visited_tuples * 4, buf.length())
}

///|
test "TreeExportSpec validates empty, out-of-range, duplicate, unknown top/bracket/skip, and 16-bit ID limit" {
  let empty : Array[ExportTestKind] = []
  let res_empty : Result[Unit, @seam.TreeExportSpecError] = try {
    ignore(@seam.TreeExportSpec(kinds=empty[:], top=ExportTestKind::Root))
    Ok(())
  } catch {
    e => Err(e)
  }
  assert_eq(res_empty, Err(@seam.TreeExportSpecError::EmptyKinds))

  let res_neg : Result[Unit, @seam.TreeExportSpecError] = try {
    ignore(
      @seam.TreeExportSpec(
        kinds=[ExportTestKind::Root, ExportTestKind::NegativeKind][:],
        top=ExportTestKind::Root,
      ),
    )
    Ok(())
  } catch {
    e => Err(e)
  }
  assert_eq(
    res_neg,
    Err(@seam.TreeExportSpecError::RawKindOutOfRange(@seam.RawKind(-1))),
  )

  let res_overflow : Result[Unit, @seam.TreeExportSpecError] = try {
    ignore(
      @seam.TreeExportSpec(
        kinds=[ExportTestKind::Root, ExportTestKind::OverflowKind][:],
        top=ExportTestKind::Root,
      ),
    )
    Ok(())
  } catch {
    e => Err(e)
  }
  assert_eq(
    res_overflow,
    Err(@seam.TreeExportSpecError::RawKindOutOfRange(@seam.RawKind(2147483647))),
  )

  let res_above_max : Result[Unit, @seam.TreeExportSpecError] = try {
    let k = @seam.RawKind(65536)
    ignore(@seam.TreeExportSpec(kinds=[k][:], top=k))
    Ok(())
  } catch {
    e => Err(e)
  }
  assert_eq(
    res_above_max,
    Err(@seam.TreeExportSpecError::RawKindOutOfRange(@seam.RawKind(65536))),
  )

  let res_dup : Result[Unit, @seam.TreeExportSpecError] = try {
    ignore(
      @seam.TreeExportSpec(
        kinds=[ExportTestKind::Root, ExportTestKind::Root][:],
        top=ExportTestKind::Root,
      ),
    )
    Ok(())
  } catch {
    e => Err(e)
  }
  assert_eq(
    res_dup,
    Err(@seam.TreeExportSpecError::DuplicateRawKind(@seam.RawKind(0))),
  )

  let res_top : Result[Unit, @seam.TreeExportSpecError] = try {
    ignore(
      @seam.TreeExportSpec(
        kinds=[ExportTestKind::Object][:],
        top=ExportTestKind::Root,
      ),
    )
    Ok(())
  } catch {
    e => Err(e)
  }
  assert_eq(
    res_top,
    Err(@seam.TreeExportSpecError::UnknownTopKind(@seam.RawKind(0))),
  )

  let res_skip_top : Result[Unit, @seam.TreeExportSpecError] = try {
    ignore(
      @seam.TreeExportSpec(
        kinds=[ExportTestKind::Root][:],
        top=ExportTestKind::Root,
        skip=[ExportTestKind::Root][:],
      ),
    )
    Ok(())
  } catch {
    e => Err(e)
  }
  assert_eq(
    res_skip_top,
    Err(@seam.TreeExportSpecError::UnknownTopKind(@seam.RawKind(0))),
  )

  let res_skip : Result[Unit, @seam.TreeExportSpecError] = try {
    ignore(
      @seam.TreeExportSpec(
        kinds=[ExportTestKind::Root][:],
        top=ExportTestKind::Root,
        skip=[ExportTestKind::Whitespace][:],
      ),
    )
    Ok(())
  } catch {
    e => Err(e)
  }
  assert_eq(
    res_skip,
    Err(@seam.TreeExportSpecError::UnknownSkipKind(@seam.RawKind(5))),
  )

  let res_bracket : Result[Unit, @seam.TreeExportSpecError] = try {
    ignore(
      @seam.TreeExportSpec(
        kinds=[ExportTestKind::Root, ExportTestKind::LBrace][:],
        top=ExportTestKind::Root,
        brackets=[(ExportTestKind::LBrace, ExportTestKind::RBrace)][:],
      ),
    )
    Ok(())
  } catch {
    e => Err(e)
  }
  assert_eq(
    res_bracket,
    Err(@seam.TreeExportSpecError::UnknownBracketKind(@seam.RawKind(3))),
  )

  // 65,536 exported kinds exceed Lezer's 16-bit Uint16Array ID range (1..=65535)
  let max_kinds = Array::makei(65536, fn(i) { @seam.RawKind(i) })
  let res_too_many : Result[Unit, @seam.TreeExportSpecError] = try {
    ignore(@seam.TreeExportSpec(kinds=max_kinds[:], top=max_kinds[0]))
    Ok(())
  } catch {
    e => Err(e)
  }
  assert_eq(
    res_too_many,
    Err(@seam.TreeExportSpecError::TooManyNodeTypes(65536)),
  )

  // Skipping 1 of the 65,536 kinds leaves exactly 65,535 exported types (valid)
  let spec_65535 = try! @seam.TreeExportSpec(
    kinds=max_kinds[:],
    top=max_kinds[0],
    skip=[max_kinds[65535]][:],
  )
  assert_eq(spec_65535.node_count(), 65535)
}

///|
test "TreeExportSpec exports postfix 4-tuples, brackets by name, and explicit skip kinds" {
  let policy = test_policy()
  let spec = try! @seam.TreeExportSpec(
    kinds=[
        ExportTestKind::Root,
        ExportTestKind::Object,
        ExportTestKind::LBrace,
        ExportTestKind::RBrace,
        ExportTestKind::Key,
        ExportTestKind::Whitespace,
        ExportTestKind::ErrorNode,
      ][:],
    top=ExportTestKind::Root,
    policy~,
    skip=[ExportTestKind::Whitespace][:],
    brackets=[(ExportTestKind::LBrace, ExportTestKind::RBrace)][:],
  )
  // Whitespace is explicitly skipped -> 6 mapped kinds (1..=6)
  assert_eq(spec.node_count(), 6)
  assert_eq(spec.node_id(@seam.RawKind(5)), None)

  let json_str = spec.to_json().stringify()
  assert_true(json_str.contains("\"closedBy\":[\"RBrace\"]"))
  assert_true(json_str.contains("\"openedBy\":[\"LBrace\"]"))
  assert_true(json_str.contains("\"top\":true"))
  assert_true(json_str.contains("\"error\":true"))

  // Build CST: Root(Object(LBrace("{") Whitespace(" ") Key("a") RBrace("}")))
  let obj = try! @seam.CstNode(
    ExportTestKind::Object,
    [
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::LBrace, "{")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::Whitespace, " ")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::Key, "a")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::RBrace, "}")),
    ][:],
    policy~,
  )
  let root = try! @seam.CstNode(
    ExportTestKind::Root,
    [@seam.CstElement::Node(obj)][:],
    policy~,
  )
  assert_eq(spec.unmapped_kinds(root), [])

  let flat = try! spec.export_flat_tree(root)
  assert_eq(flat.top_id, spec.top_id())
  assert_eq(flat.length, 4)
  assert_valid_flat_tree(flat, spec.node_count())

  // Expect 3 tokens + 1 Object node = 16 ints; Root excluded from buffer.
  assert_eq(flat.buffer.length(), 16)
  let lbrace_id = spec.node_id(@seam.RawKind(2)).unwrap()
  let rbrace_id = spec.node_id(@seam.RawKind(3)).unwrap()
  let key_id = spec.node_id(@seam.RawKind(4)).unwrap()
  let obj_id = spec.node_id(@seam.RawKind(1)).unwrap()
  assert_eq(
    flat.buffer,
    FixedArray::from_array([
      lbrace_id, 0, 1, 4, key_id, 2, 3, 4, rbrace_id, 3, 4, 4, obj_id, 0, 4, 16,
    ]),
  )

  // Reusable buffer path matches export_flat_tree exactly.
  let reusable : Array[Int32] = [999, 888]
  let meta = try! spec.export_flat_tree_into(root, reusable)
  assert_eq(meta.top_id, flat.top_id)
  assert_eq(meta.length, flat.length)
  assert_eq(FixedArray::from_array(reusable), flat.buffer)
}

///|
test "TreeExportSpec rejects unmapped root without mutating output buffer" {
  let policy = test_policy()
  let spec = try! @seam.TreeExportSpec(
    kinds=[ExportTestKind::Root][:],
    top=ExportTestKind::Root,
    policy~,
  )
  let other_root = try! @seam.CstNode(ExportTestKind::Object, [][:], policy~)
  let buf : Array[Int32] = [42]
  let res : Result[@seam.FlatTreeMeta, @seam.TreeExportError] = Ok(
    spec.export_flat_tree_into(other_root, buf),
  ) catch {
    e => Err(e)
  }
  assert_eq(res, Err(@seam.TreeExportError::UnmappedRootKind(@seam.RawKind(1))))
  assert_eq(buf, [42])
}

///|
test "TreeExportSpec range pruning and zero-width node handling" {
  let policy = test_policy()
  let spec = try! @seam.TreeExportSpec(
    kinds=[
        ExportTestKind::Root,
        ExportTestKind::Object,
        ExportTestKind::LBrace,
        ExportTestKind::RBrace,
        ExportTestKind::Key,
        ExportTestKind::ErrorNode,
      ][:],
    top=ExportTestKind::Root,
    policy~,
  )
  // Object("{a}") at [0, 3), ErrorNode("") zero-width at [3, 3), Object("{b}") at [3, 6)
  let obj1 = try! @seam.CstNode(
    ExportTestKind::Object,
    [
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::LBrace, "{")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::Key, "a")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::RBrace, "}")),
    ][:],
    policy~,
  )
  let zw = try! @seam.CstNode(ExportTestKind::ErrorNode, [][:], policy~)
  let obj2 = try! @seam.CstNode(
    ExportTestKind::Object,
    [
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::LBrace, "{")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::Key, "b")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::RBrace, "}")),
    ][:],
    policy~,
  )
  let root = try! @seam.CstNode(
    ExportTestKind::Root,
    [
      @seam.CstElement::Node(obj1),
      @seam.CstElement::Node(zw),
      @seam.CstElement::Node(obj2),
    ][:],
    policy~,
  )
  // Range [3, 6) skips obj1, includes zero-width ErrorNode at 3 and obj2 at [3, 6)
  let sliced = try! spec.export_flat_tree(root, start=3, end=6)
  assert_valid_flat_tree(sliced, spec.node_count())
  let err_id = spec.node_id(@seam.RawKind(6)).unwrap()
  let lbrace_id = spec.node_id(@seam.RawKind(2)).unwrap()
  let key_id = spec.node_id(@seam.RawKind(4)).unwrap()
  let rbrace_id = spec.node_id(@seam.RawKind(3)).unwrap()
  let obj_id = spec.node_id(@seam.RawKind(1)).unwrap()
  assert_eq(
    sliced.buffer,
    FixedArray::from_array([
      err_id, 3, 3, 4, lbrace_id, 3, 4, 4, key_id, 4, 5, 4, rbrace_id, 5, 6, 4, obj_id,
      3, 6, 16,
    ]),
  )

  // Empty range yields empty buffer
  let empty = try! spec.export_flat_tree(root, start=3, end=3)
  assert_eq(empty.buffer.length(), 0)
}

///|
test "TreeExportSpec::unmapped_kinds reports only genuinely unmapped kinds" {
  let policy = test_policy()
  let spec = try! @seam.TreeExportSpec(
    kinds=[
        ExportTestKind::Root,
        ExportTestKind::Object,
        ExportTestKind::Whitespace,
      ][:],
    top=ExportTestKind::Root,
    policy~,
    skip=[ExportTestKind::Whitespace][:],
  )
  let root = try! @seam.CstNode(
    ExportTestKind::Root,
    [
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::Whitespace, " ")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::Key, "x")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::ErrorNode, "y")),
    ][:],
    policy~,
  )
  // Whitespace is explicitly skipped; Key and ErrorNode are genuinely unmapped.
  assert_eq(spec.unmapped_kinds(root), [@seam.RawKind(4), @seam.RawKind(6)])
}

///|
fn deep_export_fixture() -> (@seam.TreeExportSpec, @seam.CstNode) {
  let spec = try! @seam.TreeExportSpec(
    kinds=[ExportTestKind::Root, ExportTestKind::Object, ExportTestKind::Key][:],
    top=ExportTestKind::Root,
  )
  let mut left = try! @seam.CstNode(
    ExportTestKind::Object,
    [@seam.CstElement::Token(@seam.CstToken(ExportTestKind::Key, "a"))][:],
  )
  for _ in 0..<10000 {
    left = try! @seam.CstNode(
      ExportTestKind::Object,
      [@seam.CstElement::Node(left)][:],
    )
  }
  let root = try! @seam.CstNode(
    ExportTestKind::Root,
    [
      @seam.CstElement::Node(left),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::Key, "b")),
    ][:],
  )
  (spec, root)
}

///|
test "TreeExportSpec handles depth-10000 trees without stack overflow" {
  let (spec, root) = deep_export_fixture()
  assert_eq(spec.unmapped_kinds(root), [])

  let full = try! spec.export_flat_tree(root)
  // 10,001 Object nodes + 2 Key tokens = 10,003 tuples * 4 = 40,012 ints
  assert_eq(full.buffer.length(), 40012)
  assert_valid_flat_tree(full, spec.node_count())

  let sliced = try! spec.export_flat_tree(root, start=1, end=2)
  assert_eq(sliced.buffer.length(), 4)
  assert_valid_flat_tree(sliced, spec.node_count())
}

///|
test "TreeExportSpec clamps partial-overlap, out-of-bounds, disjoint, and inverted ranges" {
  let policy = test_policy()
  let spec = try! @seam.TreeExportSpec(
    kinds=[
        ExportTestKind::Root,
        ExportTestKind::Object,
        ExportTestKind::LBrace,
        ExportTestKind::RBrace,
        ExportTestKind::Key,
        ExportTestKind::ErrorNode,
      ][:],
    top=ExportTestKind::Root,
    policy~,
  )
  // Object("{a}") at [0, 3), Object("{b}") at [3, 6), trailing zero-width ErrorNode at [6, 6)
  let obj1 = try! @seam.CstNode(
    ExportTestKind::Object,
    [
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::LBrace, "{")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::Key, "a")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::RBrace, "}")),
    ][:],
    policy~,
  )
  let obj2 = try! @seam.CstNode(
    ExportTestKind::Object,
    [
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::LBrace, "{")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::Key, "b")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::RBrace, "}")),
    ][:],
    policy~,
  )
  let trailing_zw = try! @seam.CstNode(
    ExportTestKind::ErrorNode,
    [][:],
    policy~,
  )
  let root = try! @seam.CstNode(
    ExportTestKind::Root,
    [
      @seam.CstElement::Node(obj1),
      @seam.CstElement::Node(obj2),
      @seam.CstElement::Node(trailing_zw),
    ][:],
    policy~,
  )
  let full = try! spec.export_flat_tree(root)

  // Negative start + past-end clamps to full tree
  let wide = try! spec.export_flat_tree(root, start=-10, end=100)
  assert_eq(wide, full)

  // Left partial overlap [-5, 2) matches [0, 2)
  let left_clamped = try! spec.export_flat_tree(root, start=-5, end=2)
  let left_exact = try! spec.export_flat_tree(root, start=0, end=2)
  assert_eq(left_clamped, left_exact)
  assert_valid_flat_tree(left_clamped, spec.node_count())

  // Right partial overlap [4, 99) includes obj2 + trailing zero-width node at 6
  let right_clamped = try! spec.export_flat_tree(root, start=4, end=99)
  assert_valid_flat_tree(right_clamped, spec.node_count())
  let err_id = spec.node_id(@seam.RawKind(6)).unwrap()
  assert_eq(right_clamped.buffer[right_clamped.buffer.length() - 4], err_id)

  // Disjoint before, disjoint after, zero-end, and inverted ranges yield empty buffer
  for pair in [(-10, -2), (-5, 0), (10, 20), (5, 2), (0, 0)] {
    let (s, e) = pair
    let empty = try! spec.export_flat_tree(root, start=s, end=e)
    assert_eq(empty.length, 6)
    assert_eq(empty.buffer.length(), 0)
  }
  let end_zero = try! spec.export_flat_tree(root, end=0)
  assert_eq(end_zero.buffer.length(), 0)

  // Trailing zero-width node at end of root is still reachable with start=6, end=None
  let tail = try! spec.export_flat_tree(root, start=6)
  assert_eq(tail.buffer, FixedArray::from_array([err_id, 6, 6, 4]))
}

///|
test "TreeExportSpec exports non-root subtree in 0-relative coordinates" {
  let policy = test_policy()
  let obj_spec = try! @seam.TreeExportSpec(
    kinds=[
        ExportTestKind::Object,
        ExportTestKind::LBrace,
        ExportTestKind::RBrace,
        ExportTestKind::Key,
      ][:],
    top=ExportTestKind::Object,
    policy~,
  )
  let obj1 = try! @seam.CstNode(
    ExportTestKind::Object,
    [
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::LBrace, "{")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::Key, "a")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::RBrace, "}")),
    ][:],
    policy~,
  )
  let obj2 = try! @seam.CstNode(
    ExportTestKind::Object,
    [
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::LBrace, "{")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::Key, "bc")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::RBrace, "}")),
    ][:],
    policy~,
  )
  let root = try! @seam.CstNode(
    ExportTestKind::Root,
    [@seam.CstElement::Node(obj1), @seam.CstElement::Node(obj2)][:],
    policy~,
  )
  let syntax_root = @seam.SyntaxNode(root)
  let child2 = syntax_root.children().collect()[1] // host span [3, 7), text_len == 4
  assert_eq(child2.start(), 3)
  assert_eq(child2.end(), 7)

  // Exporting child2.cst_node() produces 0-relative spans in 0..4, never host 3..7
  let flat = try! obj_spec.export_flat_tree(child2.cst_node())
  assert_eq(flat.length, 4)
  assert_valid_flat_tree(flat, obj_spec.node_count())
  let lbrace_id = obj_spec.node_id(@seam.RawKind(2)).unwrap()
  let key_id = obj_spec.node_id(@seam.RawKind(4)).unwrap()
  let rbrace_id = obj_spec.node_id(@seam.RawKind(3)).unwrap()
  assert_eq(
    flat.buffer,
    FixedArray::from_array([
      lbrace_id, 0, 1, 4, key_id, 1, 3, 4, rbrace_id, 3, 4, 4,
    ]),
  )

  // Local range [1, 3) selects only Key("bc")
  let viewport_flat = try! obj_spec.export_flat_tree(
    child2.cst_node(),
    start=1,
    end=3,
  )
  assert_eq(viewport_flat.buffer, FixedArray::from_array([key_id, 1, 3, 4]))
}

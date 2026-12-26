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
  let syntax = @seam.SyntaxNode(root)
  assert_eq(spec.unmapped_kinds(syntax), [])

  let flat = try! spec.export_flat_tree(syntax)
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
  let meta = try! spec.export_flat_tree_into(syntax, reusable)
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
  let syntax = @seam.SyntaxNode(other_root)
  let buf : Array[Int32] = [42]
  let res : Result[@seam.FlatTreeMeta, @seam.TreeExportError] = Ok(
    spec.export_flat_tree_into(syntax, buf),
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
  let syntax = @seam.SyntaxNode(root)

  // Range [3, 6) skips obj1, includes zero-width ErrorNode at 3 and obj2 at [3, 6)
  let sliced = try! spec.export_flat_tree(syntax, start=3, end=6)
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
  let empty = try! spec.export_flat_tree(syntax, start=3, end=3)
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
  let syntax = @seam.SyntaxNode(root)
  // Whitespace is explicitly skipped; Key and ErrorNode are genuinely unmapped.
  assert_eq(spec.unmapped_kinds(syntax), [@seam.RawKind(4), @seam.RawKind(6)])
}

///|
fn deep_export_fixture() -> (@seam.TreeExportSpec, @seam.SyntaxNode) {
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
  (spec, @seam.SyntaxNode(root))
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

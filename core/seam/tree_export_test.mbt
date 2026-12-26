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
  SparseKind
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
    SparseKind => @seam.RawKind(5000)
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
fn assert_valid_flat_tree(
  flat : @seam.FlatTree,
  node_count : Int32,
) -> Unit raise {
  let buf = flat.buffer
  assert_eq(buf.length() % 4, 0)
  assert_true(flat.top_id >= 1 && flat.top_id <= node_count)
  let mut i = buf.length() - 4
  while i >= 0 {
    let type_id = buf[i]
    let start = buf[i + 1]
    let end = buf[i + 2]
    let size = buf[i + 3]
    assert_true(type_id >= 1 && type_id <= node_count)
    assert_true(start >= 0 && start <= end && end <= flat.length)
    assert_true(size >= 4 && size % 4 == 0)
    assert_true(i + 4 - size >= 0)
    i = i - size
  }
  assert_eq(i, -4)
}

///|
test "TreeExportSpec validates empty, duplicate, unknown top, unknown bracket" {
  let empty : Array[ExportTestKind] = []
  let res_empty : Result[Unit, @seam.TreeExportSpecError] = try {
    ignore(@seam.TreeExportSpec(kinds=empty[:], top=ExportTestKind::Root))
    Ok(())
  } catch {
    e => Err(e)
  }
  assert_eq(res_empty, Err(@seam.TreeExportSpecError::EmptyKinds))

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
}

///|
test "TreeExportSpec exports postfix 4-tuples, brackets by name, and skips trivia" {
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
        ExportTestKind::SparseKind,
      ][:],
    top=ExportTestKind::Root,
    policy~,
    brackets=[(ExportTestKind::LBrace, ExportTestKind::RBrace)][:],
  )
  // Whitespace is skipped as trivia -> 7 mapped kinds (1..=7)
  assert_eq(spec.node_count(), 7)
  assert_eq(spec.node_id(@seam.RawKind(5)), None)
  assert_true(spec.node_id(@seam.RawKind(5000)) is Some(_))

  let json_str = spec.to_json_string()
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

  let flat = spec.export_flat_tree(syntax)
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
  let top_id = spec.export_flat_tree_into(syntax, reusable)
  assert_eq(top_id, flat.top_id)
  assert_eq(FixedArray::from_array(reusable), flat.buffer)
}

///|
test "TreeExportSpec range pruning and zero-width token handling" {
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
  let sliced = spec.export_flat_tree(syntax, start=3, end=6)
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
  let empty = spec.export_flat_tree(syntax, start=3, end=3)
  assert_eq(empty.buffer.length(), 0)
}

///|
test "TreeExportSpec::unmapped_kinds reports missing non-trivia kinds" {
  let policy = test_policy()
  let spec = try! @seam.TreeExportSpec(
    kinds=[ExportTestKind::Root, ExportTestKind::Object][:],
    top=ExportTestKind::Root,
    policy~,
  )
  let root = try! @seam.CstNode(
    ExportTestKind::Root,
    [
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::Whitespace, " ")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::Key, "x")),
      @seam.CstElement::Token(@seam.CstToken(ExportTestKind::SparseKind, "y")),
    ][:],
    policy~,
  )
  let syntax = @seam.SyntaxNode(root)
  // Whitespace is skipped as trivia; Key and SparseKind are reported.
  assert_eq(spec.unmapped_kinds(syntax), [@seam.RawKind(4), @seam.RawKind(5000)])
}

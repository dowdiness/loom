///|
test "RawKind equality" {
  let a = RawKind(5)
  let b = RawKind(5)
  let c = RawKind(6)
  inspect(a == b, content="true")
  inspect(a == c, content="false")
}

///|
test "CstToken constructor computes hash" {
  let t = CstToken::CstToken(RawKind(9), "hello")
  inspect(t.text(), content="hello")
  inspect(t.kind == RawKind(9), content="true")
  // Hash is nonzero
  inspect(t.hash != 0, content="true")
}

///|
test "CstToken constructor records source span" {
  let source = "alpha beta"
  let t = CstToken::CstToken(RawKind(9), source.legacy_view(start=6, end=10))
  inspect(physical_equal(t.unsafe_backing_source(), source), content="true")
  inspect(t.start_offset(), content="6")
  inspect(t.end_offset(), content="10")
  inspect(t.text(), content="beta")
}

///|
test "CstToken Eq is hash-based fast path" {
  let a = CstToken::CstToken(RawKind(9), "x")
  let b = CstToken::CstToken(RawKind(9), "x")
  let c = CstToken::CstToken(RawKind(9), "y")
  inspect(a == b, content="true")
  inspect(a == c, content="false")
}

///|
test "CstToken Eq distinguishes source-backed and synthetic zero-width tokens" {
  let source_backed = CstToken::CstToken(RawKind(9), "")
  let synthetic = CstToken::synthetic_zero_width(RawKind(9))
  inspect(source_backed == synthetic, content="false")
  inspect(source_backed.hash == synthetic.hash, content="false")
}

///|
test "CstToken text_len" {
  let t = CstToken::CstToken(RawKind(9), "hello")
  inspect(t.text_len(), content="5")
}

///|
test "CstNode constructor computes text_len and hash" {
  let tok = CstToken::CstToken(RawKind(9), "x")
  let elem = CstElement::Token(tok)
  let node = CstNode::new_unclassified(RawKind(20), [elem])
  inspect(node.text_len, content="1")
  inspect(node.hash != 0, content="true")
}

///|
test "CstNode Eq: identical nodes are equal" {
  let a = CstNode::new_unclassified(RawKind(0), [])
  let b = CstNode::new_unclassified(RawKind(0), [])
  inspect(a == b, content="true")
}

///|
test "CstNode Eq: different kind not equal" {
  let a = CstNode::new_unclassified(RawKind(0), [])
  let b = CstNode::new_unclassified(RawKind(1), [])
  inspect(a == b, content="false")
}

///|
test "CstElement text_len and kind" {
  let tok = CstToken::CstToken(RawKind(9), "hello")
  let elem = CstElement::Token(tok)
  inspect(elem.text_len(), content="5")
  inspect(elem.kind() == RawKind(9), content="true")
}

///|
test "CstNode token_count: no trivia_kind counts all leaf tokens" {
  let ws_tok = CstToken::CstToken(RawKind(11), " ")
  let id_tok = CstToken::CstToken(RawKind(9), "x")
  let node = CstNode::new_unclassified(RawKind(20), [
    CstElement::Token(id_tok),
    CstElement::Token(ws_tok),
  ])
  inspect(node.token_count, content="2")
}

///|
test "CstNode token_count: trivia_kind excludes whitespace" {
  let ws_kind = RawKind(11)
  let policy = CstMetadataPolicy::new([ws_kind])
  let ws_tok = CstToken::CstToken(ws_kind, " ")
  let id_tok = CstToken::CstToken(RawKind(9), "x")
  let node = CstNode::new(
    RawKind(20),
    [CstElement::Token(id_tok), CstElement::Token(ws_tok)],
    policy~,
  )
  inspect(node.token_count, content="1")
}

///|
test "CstNode token_count: propagates through sub-nodes" {
  let ws_kind = RawKind(11)
  let policy = CstMetadataPolicy::new([ws_kind])
  let ws_tok = CstToken::CstToken(ws_kind, " ")
  let id_tok = CstToken::CstToken(RawKind(9), "x")
  let int_tok = CstToken::CstToken(RawKind(10), "1")
  let inner = CstNode::new(RawKind(19), [CstElement::Token(int_tok)], policy~)
  let root = CstNode::new(
    RawKind(16),
    [
      CstElement::Token(id_tok),
      CstElement::Token(ws_tok),
      CstElement::Node(inner),
    ],
    policy~,
  )
  // id_tok (1) + ws_tok (excluded) + inner.token_count (1) = 2
  inspect(root.token_count, content="2")
}

///|
test "has_errors detects error node kind" {
  let error_node_kind = RawKind(21)
  let error_token_kind = RawKind(12)
  let err = CstNode::new_unclassified(error_node_kind, [])
  inspect(err.has_errors(error_node_kind, error_token_kind), content="true")
}

///|
test "has_errors returns false for clean node" {
  let error_node_kind = RawKind(21)
  let error_token_kind = RawKind(12)
  let clean = CstNode::new_unclassified(RawKind(22), [])
  inspect(clean.has_errors(error_node_kind, error_token_kind), content="false")
}

///|
test "CstNode::first_token: returns first non-trivia token" {
  // ws token (kind 11 = WhitespaceToken), then ident token (kind 9 = IdentToken)
  let ws = CstToken::CstToken(RawKind(11), " ")
  let id = CstToken::CstToken(RawKind(9), "x")
  let cst = CstNode::new_unclassified(RawKind(22), [
    CstElement::Token(ws),
    CstElement::Token(id),
  ])
  let is_trivia = fn(k : RawKind) { k == RawKind(11) }
  match cst.first_token(is_trivia) {
    Some(t) => inspect(t.text(), content="x")
    None => inspect("none", content="x")
  }
}

///|
test "CstNode::first_token: descends into child nodes" {
  let id = CstToken::CstToken(RawKind(9), "y")
  let inner = CstNode::new_unclassified(RawKind(20), [CstElement::Token(id)])
  let outer = CstNode::new_unclassified(RawKind(22), [CstElement::Node(inner)])
  let is_trivia = fn(_k : RawKind) { false }
  match outer.first_token(is_trivia) {
    Some(t) => inspect(t.text(), content="y")
    None => inspect("none", content="y")
  }
}

///|
test "CstNode::first_token: returns None for empty node" {
  let cst = CstNode::new_unclassified(RawKind(22), [])
  let is_trivia = fn(_k : RawKind) { false }
  inspect(cst.first_token(is_trivia) is None, content="true")
}

///|
test "CstNode::first_token: returns None when all tokens are trivia" {
  let ws = CstToken::CstToken(RawKind(11), " ")
  let cst = CstNode::new_unclassified(RawKind(22), [CstElement::Token(ws)])
  let is_trivia = fn(k : RawKind) { k == RawKind(11) }
  inspect(cst.first_token(is_trivia) is None, content="true")
}

///|
test "with_replaced_child replaces correctly" {
  let tok_a = CstToken::CstToken(RawKind(1), "a")
  let tok_b = CstToken::CstToken(RawKind(2), "b")
  let tok_c = CstToken::CstToken(RawKind(3), "c")
  let root = CstNode::new_unclassified(RawKind(100), [
    CstElement::Token(tok_a),
    CstElement::Token(tok_b),
  ])
  inspect(root.text_len, content="2")
  let new_root = root.with_replaced_child(1, CstElement::Token(tok_c))
  inspect(new_root.text_len, content="2")
  inspect(new_root.kind, content="RawKind(100)")
  // Original unchanged
  inspect(root.children[1].text_len(), content="1")
}

///|
test "with_replaced_child recomputes metadata" {
  let tok_a = CstToken::CstToken(RawKind(1), "a")
  let tok_bc = CstToken::CstToken(RawKind(2), "bc")
  let root = CstNode::new_unclassified(RawKind(100), [CstElement::Token(tok_a)])
  inspect(root.text_len, content="1")
  inspect(root.token_count, content="1")
  let new_root = root.with_replaced_child(0, CstElement::Token(tok_bc))
  // Verify actual child was replaced
  match new_root.children[0] {
    CstElement::Token(t) => inspect(t.text(), content="bc")
    _ => abort("expected token child")
  }
  inspect(new_root.text_len, content="2")
  inspect(new_root.token_count, content="1")
  inspect(root.hash == new_root.hash, content="false")
}

///|
test "CstNode collections resolve forced cached-hash collisions with Eq" {
  let first = CstNode::new_unclassified(RawKind(10), [
    CstElement::Token(CstToken::CstToken(RawKind(1), "first")),
  ])
  let actual_second = CstNode::new_unclassified(RawKind(10), [
    CstElement::Token(CstToken::CstToken(RawKind(1), "second")),
  ])
  let forced_collision = CstNode::{ ..actual_second, hash: first.hash, }
  assert_false(first == forced_collision)
  let values : @hashmap.HashMap[CstNode, String] = @hashmap.HashMap([])
  values.set(first, "first")
  values.set(forced_collision, "second")
  assert_eq(values.length(), 2)
  assert_eq(values.get(first), Some("first"))
  assert_eq(values.get(forced_collision), Some("second"))
  let interner = NodeInterner::new()
  let _ = interner.intern_node(first)
  let _ = interner.intern_node(forced_collision)
  assert_eq(interner.size(), 2)
}

///|
test "CstNode::child_node_at_offset small flat node (linear path)" {
  let ws = CstElement::Token(CstToken::CstToken(RawKind(1), " "))
  let a = CstNode::new_unclassified(RawKind(10), [
    CstElement::Token(CstToken::CstToken(RawKind(2), "abc")),
  ])
  let b = CstNode::new_unclassified(RawKind(11), [
    CstElement::Token(CstToken::CstToken(RawKind(2), "xy")),
  ])
  // Layout: [0..1)=" ", [1..4)=a("abc"), [4..5)=" ", [5..7)=b("xy")
  let parent = CstNode::new_unclassified(RawKind(99), [
    ws,
    CstElement::Node(a),
    ws,
    CstElement::Node(b),
  ])
  assert_true(parent.child_ends is None)
  assert_eq(parent.child_node_at_offset(-1), None)
  assert_eq(parent.child_node_at_offset(0), None)
  assert_eq(parent.child_node_at_offset(1), Some((a, 1)))
  assert_eq(parent.child_node_at_offset(2), Some((a, 1)))
  assert_eq(parent.child_node_at_offset(3), Some((a, 1)))
  assert_eq(parent.child_node_at_offset(4), None)
  assert_eq(parent.child_node_at_offset(5), Some((b, 5)))
  assert_eq(parent.child_node_at_offset(6), Some((b, 5)))
  assert_eq(parent.child_node_at_offset(7), None)
  assert_eq(parent.child_node_at_offset(100), None)
}

///|
test "CstNode::child_node_at_offset large flat heterogeneous node (binary search path)" {
  let children : Array[CstElement] = []
  let expected : Array[(CstNode, Int32, Int32)] = []
  let mut off = 0
  for i = 0; i < 30; i = i + 1 {
    // Alternate node kinds so balance_children would never group them
    let kind = RawKind(10 + i % 3)
    let text = if i % 2 == 0 { "aa" } else { "bbb" }
    let node = CstNode::new_unclassified(kind, [
      CstElement::Token(CstToken::CstToken(RawKind(2), text)),
    ])
    let len = node.text_len()
    expected.push((node, off, off + len))
    children.push(CstElement::Node(node))
    off = off + len
    // Interleave a 1-byte separator token
    children.push(CstElement::Token(CstToken::CstToken(RawKind(1), ",")))
    off = off + 1
  }
  let parent = CstNode::new_unclassified(RawKind(99), children)
  assert_true(parent.child_ends is Some(_))
  for entry in expected {
    let (node, start, end) = entry
    for pos = start; pos < end; pos = pos + 1 {
      assert_eq(parent.child_node_at_offset(pos), Some((node, start)))
    }
    // The separator token right after this node returns None
    assert_eq(parent.child_node_at_offset(end), None)
  }
  assert_eq(parent.child_node_at_offset(-1), None)
  assert_eq(parent.child_node_at_offset(parent.text_len()), None)
}

///|
test "CstNode::child_node_at_offset skips zero-width tokens and nodes" {
  let zero_tok = CstElement::Token(CstToken::CstToken(RawKind(1), ""))
  let zero_node = CstElement::Node(CstNode::new_unclassified(RawKind(20), []))
  let children : Array[CstElement] = [zero_tok, zero_node]
  let expected : Array[(CstNode, Int32)] = []
  let mut off = 0
  for i = 0; i < 12; i = i + 1 {
    let node = CstNode::new_unclassified(RawKind(30 + i % 2), [
      CstElement::Token(CstToken::CstToken(RawKind(2), "ab")),
    ])
    expected.push((node, off))
    children.push(CstElement::Node(node))
    children.push(zero_node)
    children.push(zero_tok)
    off = off + 2
  }
  let parent = CstNode::new_unclassified(RawKind(99), children)
  assert_true(parent.child_ends is Some(_))
  for entry in expected {
    let (node, start) = entry
    assert_eq(parent.child_node_at_offset(start), Some((node, start)))
    assert_eq(parent.child_node_at_offset(start + 1), Some((node, start)))
  }
  assert_eq(parent.child_node_at_offset(off), None)
}

///|
test "CstNode::child_node_at_offset traverses balanced repeat_group_kind transparently" {
  let buf = EventBuffer::new()
  let item_kind = RawKind(50)
  let tok_kind = RawKind(2)
  let sep_kind = RawKind(3)
  let count = 70
  for i = 0; i < count; i = i + 1 {
    buf.push(StartNode(item_kind))
    buf.push(Token(tok_kind, "item"))
    buf.push(FinishNode)
    if i + 1 < count {
      buf.push(Token(sep_kind, ","))
    }
  }
  let root = buf.build_tree(
    RawKind(100),
    policy=CstMetadataPolicy::unclassified(),
  )
  // Verify EventBuffer actually produced repeat_group_kind wrappers
  let mut has_rg = false
  for elem in root.children() {
    match elem {
      Node(n) if n.kind() == repeat_group_kind => has_rg = true
      _ => ()
    }
  }
  assert_true(has_rg)
  // Every item starts at i * 5 with length 4; separator at i * 5 + 4
  for i = 0; i < count; i = i + 1 {
    let start = i * 5
    for delta = 0; delta < 4; delta = delta + 1 {
      match root.child_node_at_offset(start + delta) {
        Some((n, rel)) => {
          assert_eq(n.kind(), item_kind)
          assert_eq(n.text_len(), 4)
          assert_eq(rel, start)
        }
        None =>
          abort("expected item node at offset " + (start + delta).to_string())
      }
    }
    if i + 1 < count {
      assert_eq(root.child_node_at_offset(start + 4), None)
    }
  }
  assert_eq(root.child_node_at_offset(root.text_len()), None)
}

///|
test "CstNode::with_replaced_child refreshes child_ends offset index" {
  let children : Array[CstElement] = []
  for i = 0; i < 12; i = i + 1 {
    let node = CstNode::new_unclassified(RawKind(10 + i % 3), [
      CstElement::Token(CstToken::CstToken(RawKind(2), "xx")),
    ])
    children.push(CstElement::Node(node))
  }
  let parent = CstNode::new_unclassified(RawKind(99), children)
  let wider = CstNode::new_unclassified(RawKind(77), [
    CstElement::Token(CstToken::CstToken(RawKind(2), "12345")),
  ])
  let updated = parent.with_replaced_child(2, CstElement::Node(wider))
  // Child 2 is now at [4..9), child 3 shifts from 6 to 9
  assert_eq(updated.child_node_at_offset(4), Some((wider, 4)))
  assert_eq(updated.child_node_at_offset(8), Some((wider, 4)))
  match updated.child_node_at_offset(9) {
    Some((n, rel)) => {
      assert_eq(n.kind(), RawKind(10))
      assert_eq(rel, 9)
    }
    None => abort("expected shifted child 3 at offset 9")
  }
}

///|
test "CstNode::child_at_offset returns both tokens and nodes across flat and repeat_group" {
  let buf = EventBuffer::new()
  let item_kind = RawKind(50)
  let tok_kind = RawKind(2)
  let sep_kind = RawKind(3)
  let count = 20
  for i = 0; i < count; i = i + 1 {
    buf.push(StartNode(item_kind))
    buf.push(Token(tok_kind, "ab"))
    buf.push(FinishNode)
    if i + 1 < count {
      buf.push(Token(sep_kind, ","))
    }
  }
  let root = buf.build_tree(
    RawKind(100),
    policy=CstMetadataPolicy::unclassified(),
  )
  // Item i at [3*i, 3*i+2), comma at [3*i+2, 3*i+3)
  for i = 0; i < count; i = i + 1 {
    let start = i * 3
    match root.child_at_offset(start) {
      Some((Node(n), rel)) => {
        assert_eq(n.kind(), item_kind)
        assert_eq(rel, start)
      }
      _ => abort("expected item node")
    }
    if i + 1 < count {
      match root.child_at_offset(start + 2) {
        Some((Token(t), rel)) => {
          assert_eq(t.kind, sep_kind)
          assert_eq(t.text(), ",")
          assert_eq(rel, start + 2)
        }
        _ => abort("expected separator token")
      }
    }
  }
  assert_eq(root.child_at_offset(-1), None)
  assert_eq(root.child_at_offset(root.text_len()), None)
}

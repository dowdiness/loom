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
test "CstNode::first_token: returns first token in source order" {
  let ws = CstToken::CstToken(RawKind(11), " ")
  let id = CstToken::CstToken(RawKind(9), "x")
  let cst = CstNode::new_unclassified(RawKind(22), [
    CstElement::Token(ws),
    CstElement::Token(id),
  ])
  match cst.first_token() {
    Some(t) => inspect(t.text(), content=" ")
    None => inspect("none", content=" ")
  }
  // Trivia filtering composes with deep_tokens().find_first(...)
  let non_trivia = cst.deep_tokens().find_first(t => t.kind != RawKind(11))
  assert_eq(non_trivia.map(t => t.text().to_owned()), Some("x"))
}

///|
test "CstNode::first_token: descends into child nodes" {
  let id = CstToken::CstToken(RawKind(9), "y")
  let inner = CstNode::new_unclassified(RawKind(20), [CstElement::Token(id)])
  let outer = CstNode::new_unclassified(RawKind(22), [CstElement::Node(inner)])
  match outer.first_token() {
    Some(t) => inspect(t.text(), content="y")
    None => inspect("none", content="y")
  }
}

///|
test "CstNode::first_token: returns None for empty node" {
  let cst = CstNode::new_unclassified(RawKind(22), [])
  inspect(cst.first_token() is None, content="true")
}

///|
test "CstNode::deep_tokens yields all subtree tokens in source order" {
  let a = CstToken::CstToken(RawKind(1), "a")
  let b = CstToken::CstToken(RawKind(2), "b")
  let c = CstToken::CstToken(RawKind(3), "c")
  let inner = CstNode::new_unclassified(RawKind(20), [
    CstElement::Token(a),
    CstElement::Token(b),
  ])
  let outer = CstNode::new_unclassified(RawKind(22), [
    CstElement::Node(inner),
    CstElement::Token(c),
  ])
  let texts = outer.deep_tokens().map(t => t.text().to_owned()).to_array()
  assert_eq(texts, ["a", "b", "c"])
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
test "CstNode::locate_child small flat node (linear path)" {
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
  assert_eq(parent.locate_child(-1), None)
  assert_eq(parent.locate_child(0), Some({ element: ws, index: 0, offset: 0, }))
  assert_eq(
    parent.locate_child(1),
    Some({ element: CstElement::Node(a), index: 1, offset: 1, }),
  )
  assert_eq(
    parent.locate_child(2),
    Some({ element: CstElement::Node(a), index: 1, offset: 1, }),
  )
  assert_eq(
    parent.locate_child(3),
    Some({ element: CstElement::Node(a), index: 1, offset: 1, }),
  )
  assert_eq(parent.locate_child(4), Some({ element: ws, index: 2, offset: 4, }))
  assert_eq(
    parent.locate_child(5),
    Some({ element: CstElement::Node(b), index: 3, offset: 5, }),
  )
  assert_eq(
    parent.locate_child(6),
    Some({ element: CstElement::Node(b), index: 3, offset: 5, }),
  )
  assert_eq(parent.locate_child(7), None)
  assert_eq(parent.locate_child(100), None)
}

///|
test "CstNode::locate_child large flat heterogeneous node (binary search path)" {
  let children : Array[CstElement] = []
  let expected : Array[(CstNode, Int32, Int32, Int32)] = []
  let sep = CstElement::Token(CstToken::CstToken(RawKind(1), ","))
  let mut off = 0
  for i = 0; i < 30; i = i + 1 {
    let kind = RawKind(10 + i % 3)
    let text = if i % 2 == 0 { "aa" } else { "bbb" }
    let node = CstNode::new_unclassified(kind, [
      CstElement::Token(CstToken::CstToken(RawKind(2), text)),
    ])
    let len = node.text_len()
    expected.push((node, i * 2, off, off + len))
    children.push(CstElement::Node(node))
    off = off + len
    children.push(sep)
    off = off + 1
  }
  let parent = CstNode::new_unclassified(RawKind(99), children)
  assert_true(parent.child_ends is Some(_))
  for entry in expected {
    let (node, index, start, end) = entry
    for pos = start; pos < end; pos = pos + 1 {
      assert_eq(
        parent.locate_child(pos),
        Some({ element: CstElement::Node(node), index, offset: start, }),
      )
    }
    assert_eq(
      parent.locate_child(end),
      Some({ element: sep, index: index + 1, offset: end, }),
    )
  }
  assert_eq(parent.locate_child(-1), None)
  assert_eq(parent.locate_child(parent.text_len()), None)
}

///|
test "CstNode::locate_child skips zero-width tokens and nodes" {
  let zero_tok = CstElement::Token(CstToken::CstToken(RawKind(1), ""))
  let zero_node = CstElement::Node(CstNode::new_unclassified(RawKind(20), []))
  let children : Array[CstElement] = [zero_tok, zero_node]
  let expected : Array[(CstNode, Int32, Int32)] = []
  let mut off = 0
  for i = 0; i < 12; i = i + 1 {
    let node = CstNode::new_unclassified(RawKind(30 + i % 2), [
      CstElement::Token(CstToken::CstToken(RawKind(2), "ab")),
    ])
    expected.push((node, children.length(), off))
    children.push(CstElement::Node(node))
    children.push(zero_node)
    children.push(zero_tok)
    off = off + 2
  }
  let parent = CstNode::new_unclassified(RawKind(99), children)
  assert_true(parent.child_ends is Some(_))
  for entry in expected {
    let (node, index, start) = entry
    assert_eq(
      parent.locate_child(start),
      Some({ element: CstElement::Node(node), index, offset: start, }),
    )
    assert_eq(
      parent.locate_child(start + 1),
      Some({ element: CstElement::Node(node), index, offset: start, }),
    )
  }
  assert_eq(parent.locate_child(off), None)
}

///|
test "CstNode::locate_child indexes large homogeneous sibling lists" {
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
  assert_true(root.child_ends is Some(_))
  assert_eq(root.elements().length(), count * 2 - 1)
  for i = 0; i < count; i = i + 1 {
    let start = i * 5
    let item_index = i * 2
    for delta = 0; delta < 4; delta = delta + 1 {
      match root.locate_child(start + delta) {
        Some({ element: Node(n), index, offset, }) => {
          assert_eq(n.kind(), item_kind)
          assert_eq(n.text_len(), 4)
          assert_eq(index, item_index)
          assert_eq(offset, start)
        }
        _ =>
          abort("expected item node at offset " + (start + delta).to_string())
      }
    }
    if i + 1 < count {
      match root.locate_child(start + 4) {
        Some({ element: Token(t), index, offset, }) => {
          assert_eq(t.kind, sep_kind)
          assert_eq(t.text(), ",")
          assert_eq(index, item_index + 1)
          assert_eq(offset, start + 4)
        }
        _ => abort("expected separator token")
      }
    }
  }
  assert_eq(root.locate_child(root.text_len()), None)
}

///|
test "CstNode green-tree query helpers" {
  let ws = CstToken::CstToken(RawKind(1), " ")
  let plus = CstToken::CstToken(RawKind(2), "+")
  let a_tok = CstToken::CstToken(RawKind(3), "1")
  let b_tok = CstToken::CstToken(RawKind(3), "2")
  let a = CstNode::new_unclassified(RawKind(10), [CstElement::Token(a_tok)])
  let b = CstNode::new_unclassified(RawKind(11), [CstElement::Token(b_tok)])
  let c = CstNode::new_unclassified(RawKind(10), [
    CstElement::Token(CstToken::CstToken(RawKind(3), "3")),
  ])
  let parent = CstNode::new_unclassified(RawKind(99), [
    CstElement::Node(a),
    CstElement::Token(ws),
    CstElement::Token(plus),
    CstElement::Token(ws),
    CstElement::Node(b),
    CstElement::Node(c),
  ])

  assert_eq(parent.elements().length(), 6)
  assert_eq(parent.children().to_array(), [a, b, c])
  assert_eq(parent.first_child(), Some(a))
  assert_eq(parent.nth_child(-1), None)
  assert_eq(parent.nth_child(0), Some(a))
  assert_eq(parent.nth_child(1), Some(b))
  assert_eq(parent.nth_child(2), Some(c))
  assert_eq(parent.nth_child(3), None)

  assert_eq(parent.tokens().to_array(), [ws, plus, ws])

  assert_eq(parent.child_of_kind(RawKind(10)), Some(a))
  assert_eq(parent.child_of_kind(RawKind(11)), Some(b))
  assert_eq(parent.child_of_kind(RawKind(42)), None)
  assert_eq(parent.children_of_kind(RawKind(10)).to_array(), [a, c])
  assert_eq(parent.children_of_kind(RawKind(42)).to_array(), [])

  assert_eq(parent.token_of_kind(RawKind(2)), Some(plus))
  assert_eq(parent.token_of_kind(RawKind(3)), None)
  assert_eq(parent.tokens_of_kind(RawKind(1)).to_array(), [ws, ws])
  assert_eq(parent.tokens_of_kind(RawKind(42)).to_array(), [])

  assert_eq(parent.text(), "1 + 23")
  assert_eq(SyntaxNode::from_cst(parent).text(), "1 + 23")
}

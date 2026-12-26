///|
test "RawKind equality" {
  let a = RawKind(5)
  let b = RawKind(5)
  let c = RawKind(6)
  assert_eq(a, b)
  assert_not_eq(a, c)
}

///|
test "CstToken constructor computes hash" {
  let t = CstToken::CstToken(RawKind(9), "hello")
  inspect(t.text(), content="hello")
  assert_eq(t.kind, RawKind(9))
  // Hash is nonzero
  inspect(t.hash != 0, content="true")
}

///|
test "CstToken constructor records source span" {
  let source = "alpha beta"
  let t = CstToken::CstToken(RawKind(9), source[6:10])
  inspect(physical_equal(t.source, source), content="true")
  inspect(t.start, content="6")
  inspect(t.end, content="10")
  inspect(t.text(), content="beta")
}

///|
test "CstToken Eq is hash-based fast path" {
  let a = CstToken::CstToken(RawKind(9), "x")
  let b = CstToken::CstToken(RawKind(9), "x")
  let c = CstToken::CstToken(RawKind(9), "y")
  assert_eq(a, b)
  assert_not_eq(a, c)
}

///|
test "CstToken Eq distinguishes source-backed and synthetic zero-width tokens" {
  let source_backed = CstToken::CstToken(RawKind(9), "")
  let synthetic = CstToken::placeholder(RawKind(9))
  assert_not_eq(source_backed, synthetic)
  assert_not_eq(source_backed.hash, synthetic.hash)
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
  let node = CstNode(RawKind(20), [elem])
  inspect(node.text_len, content="1")
  inspect(node.hash != 0, content="true")
}

///|
test "CstNode Eq: identical nodes are equal" {
  let a = CstNode(RawKind(0), [])
  let b = CstNode(RawKind(0), [])
  assert_eq(a, b)
}

///|
test "CstNode Eq: different kind not equal" {
  let a = CstNode(RawKind(0), [])
  let b = CstNode(RawKind(1), [])
  assert_not_eq(a, b)
}

///|
test "CstElement text_len and kind" {
  let tok = CstToken::CstToken(RawKind(9), "hello")
  let elem = CstElement::Token(tok)
  inspect(elem.text_len(), content="5")
  assert_eq(elem.kind(), RawKind(9))
}

///|
test "CstNode token_count: no trivia_kind counts all leaf tokens" {
  let ws_tok = CstToken::CstToken(RawKind(11), " ")
  let id_tok = CstToken::CstToken(RawKind(9), "x")
  let node = CstNode(RawKind(20), [
    CstElement::Token(id_tok),
    CstElement::Token(ws_tok),
  ])
  inspect(node.token_count, content="2")
}

///|
test "CstNode token_count: trivia_kind excludes whitespace" {
  let ws_kind = RawKind(11)
  let policy = SyntaxPolicy(trivia_kinds=[ws_kind])
  let ws_tok = CstToken::CstToken(ws_kind, " ")
  let id_tok = CstToken::CstToken(RawKind(9), "x")
  let node = CstNode(
    RawKind(20),
    [CstElement::Token(id_tok), CstElement::Token(ws_tok)],
    policy~,
  )
  inspect(node.token_count, content="1")
}

///|
test "CstNode token_count: propagates through sub-nodes" {
  let ws_kind = RawKind(11)
  let policy = SyntaxPolicy(trivia_kinds=[ws_kind])
  let ws_tok = CstToken::CstToken(ws_kind, " ")
  let id_tok = CstToken::CstToken(RawKind(9), "x")
  let int_tok = CstToken::CstToken(RawKind(10), "1")
  let inner = CstNode(RawKind(19), [CstElement::Token(int_tok)], policy~)
  let root = CstNode(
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
test "contains_error detects error node kind" {
  let error_node_kind = RawKind(21)
  let error_token_kind = RawKind(12)
  let policy = SyntaxPolicy(
    error_kinds=[error_node_kind],
    incomplete_kind=error_token_kind,
  )
  let err = CstNode(error_node_kind, [], policy~)
  inspect(err.contains_error(), content="true")
}

///|
test "contains_error returns false for clean node" {
  let error_node_kind = RawKind(21)
  let error_token_kind = RawKind(12)
  let policy = SyntaxPolicy(
    error_kinds=[error_node_kind],
    incomplete_kind=error_token_kind,
  )
  let clean = CstNode(RawKind(22), [], policy~)
  inspect(clean.contains_error(), content="false")
}

///|
test "CstNode::first_token: returns first token in source order" {
  let ws = CstToken::CstToken(RawKind(11), " ")
  let id = CstToken::CstToken(RawKind(9), "x")
  let cst = CstNode(RawKind(22), [CstElement::Token(ws), CstElement::Token(id)])
  match cst.first_token() {
    Some(t) => inspect(t.text(), content=" ")
    None => inspect("none", content=" ")
  }
  // Trivia filtering composes with all_tokens().find_first(...)
  let non_trivia = cst.tokens().find_first(t => t.kind != RawKind(11))
  assert_eq(non_trivia.map(t => t.text().to_owned()), Some("x"))
}

///|
test "CstNode::first_token: descends into child nodes" {
  let id = CstToken::CstToken(RawKind(9), "y")
  let inner = CstNode(RawKind(20), [CstElement::Token(id)])
  let outer = CstNode(RawKind(22), [CstElement::Node(inner)])
  match outer.first_token() {
    Some(t) => inspect(t.text(), content="y")
    None => inspect("none", content="y")
  }
}

///|
test "CstNode::first_token: returns None for empty node" {
  let cst = CstNode(RawKind(22), [])
  inspect(cst.first_token() is None, content="true")
}

///|
test "CstNode::tokens yields all subtree tokens in source order" {
  let a = CstToken::CstToken(RawKind(1), "a")
  let b = CstToken::CstToken(RawKind(2), "b")
  let c = CstToken::CstToken(RawKind(3), "c")
  let inner = CstNode(RawKind(20), [CstElement::Token(a), CstElement::Token(b)])
  let outer = CstNode(RawKind(22), [
    CstElement::Node(inner),
    CstElement::Token(c),
  ])
  let texts = outer.tokens().map(t => t.text().to_owned()).to_array()
  assert_eq(texts, ["a", "b", "c"])
}

///|
test "CstNode collections resolve forced cached-hash collisions with Eq" {
  let first = CstNode(RawKind(10), [
    CstElement::Token(CstToken::CstToken(RawKind(1), "first")),
  ])
  let actual_second = CstNode(RawKind(10), [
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
  let interner = NodeInterner()
  let _ = interner.intern(first)
  let _ = interner.intern(forced_collision)
  assert_eq(interner.size(), 2)
}

///|
test "CstNode green-tree query helpers" {
  let ws = CstToken::CstToken(RawKind(1), " ")
  let plus = CstToken::CstToken(RawKind(2), "+")
  let a_tok = CstToken::CstToken(RawKind(3), "1")
  let b_tok = CstToken::CstToken(RawKind(3), "2")
  let a = CstNode(RawKind(10), [CstElement::Token(a_tok)])
  let b = CstNode(RawKind(11), [CstElement::Token(b_tok)])
  let c = CstNode(RawKind(10), [
    CstElement::Token(CstToken::CstToken(RawKind(3), "3")),
  ])
  let parent = CstNode(RawKind(99), [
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

  assert_eq(parent.direct_tokens().to_array(), [ws, plus, ws])

  assert_eq(parent.child(RawKind(10)), Some(a))
  assert_eq(parent.child(RawKind(11)), Some(b))
  assert_eq(parent.child(RawKind(42)), None)
  assert_eq(parent.children_of(RawKind(10)).to_array(), [a, c])
  assert_eq(parent.children_of(RawKind(42)).to_array(), [])

  assert_eq(parent.token(RawKind(2)), Some(plus))
  assert_eq(parent.token(RawKind(3)), None)
  assert_eq(parent.tokens_of(RawKind(1)).to_array(), [ws, ws])
  assert_eq(parent.tokens_of(RawKind(42)).to_array(), [])

  assert_eq(parent.text(), "1 + 23")
  assert_eq(SyntaxNode(parent).text(), "1 + 23")
}

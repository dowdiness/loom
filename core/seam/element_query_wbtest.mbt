///|
test "projection token cardinality helpers accept exactly one direct token" {
  let number_kind = RawKind(34)
  let call_kind = RawKind(35)
  let call = SyntaxNode(
    CstNode(call_kind, [CstElement::Token(CstToken::CstToken(number_kind, "2"))]),
  )
  let tok = call.query_tokens(number_kind).expect_one(message="one number")
  inspect(tok.text(), content="2")
  let opt = call
    .query_tokens(RawKind(99))
    .expect_optional(message="optional missing")
  inspect(opt is None, content="true")
}

///|
test "projection token cardinality helpers reject malformed direct slots" {
  let comma_kind = RawKind(40)
  let number_kind = RawKind(41)
  let call_kind = RawKind(42)
  let first = CstToken::CstToken(number_kind, "1")
  let comma = CstToken::CstToken(comma_kind, ",")
  let second = CstToken::CstToken(number_kind, "2")
  let call = SyntaxNode(
    CstNode(call_kind, [
      CstElement::Token(first),
      CstElement::Token(comma),
      CstElement::Token(second),
    ]),
  )

  try call.query_tokens(comma_kind).expect_none(message="no comma") catch {
    CardinalityError(
      message~,
      element_kind~,
      expected~,
      actual~,
      start~,
      end~,
      ..
    ) => {
      inspect(message, content="no comma")
      assert_eq(element_kind, Token)
      assert_eq(expected, Zero)
      inspect(actual, content="1")
      inspect(start, content="1")
      inspect(end, content="2")
    }
  } noraise {
    _ => fail("direct comma should be rejected")
  }
  try
    call.query_tokens(number_kind).expect_optional(message="optional number")
  catch {
    CardinalityError(expected~, actual~, start~, end~, ..) => {
      assert_eq(expected, AtMostOne)
      inspect(actual, content="2")
      inspect(start, content="0")
      inspect(end, content="3")
    }
  } noraise {
    _ => fail("two direct numbers should reject optional cardinality")
  }
  let tokens = call.query_tokens(number_kind).expect_many(message="numbers")
  inspect(tokens.length(), content="2")
  inspect(tokens[0].text(), content="1")
  inspect(tokens[1].text(), content="2")

  let empty = SyntaxNode(CstNode(call_kind, []))
  try
    empty.query_tokens(number_kind).expect_many(message="required tokens")
  catch {
    CardinalityError(message~, expected~, actual~, start~, end~, ..) => {
      inspect(message, content="required tokens")
      assert_eq(expected, AtLeastOne)
      inspect(actual, content="0")
      inspect(start, content="0")
      inspect(end, content="0")
    }
  } noraise {
    _ => fail("missing direct tokens should reject required cardinality")
  }
}

///|
test "projection token cardinality helpers do not accept nested callback tokens" {
  let method_kind = RawKind(50)
  let callback_kind = RawKind(51)
  let number_kind = RawKind(52)
  let callback = CstNode(callback_kind, [
    CstElement::Token(CstToken::CstToken(number_kind, "2")),
  ])
  let call = SyntaxNode(CstNode(method_kind, [CstElement::Node(callback)]))
  try
    call
    .query_tokens(number_kind)
    .expect_one(message="expected direct numeric argument")
  catch {
    CardinalityError(message~, actual~, start~, end~, ..) => {
      inspect(message, content="expected direct numeric argument")
      inspect(actual, content="0")
      inspect(start, content="0")
      inspect(end, content="1")
    }
  } noraise {
    _ => fail("nested token must not satisfy direct numeric argument")
  }
}

///|
test "projection child cardinality helpers preserve direct child ranges" {
  let child_kind = RawKind(60)
  let other_kind = RawKind(61)
  let root_kind = RawKind(62)
  let child1 = CstNode(child_kind, [
    CstElement::Token(CstToken::CstToken(RawKind(63), "ab")),
  ])
  let other = CstNode(other_kind, [
    CstElement::Token(CstToken::CstToken(RawKind(64), "c")),
  ])
  let child2 = CstNode(child_kind, [
    CstElement::Token(CstToken::CstToken(RawKind(65), "de")),
  ])
  let root = SyntaxNode(
    CstNode(root_kind, [
      CstElement::Node(child1),
      CstElement::Node(other),
      CstElement::Node(child2),
    ]),
  )

  let node = root.query_children(other_kind).expect_one(message="one other")
  inspect(node.start(), content="2")
  inspect(node.end(), content="3")
  try
    root.query_children(child_kind).expect_optional(message="optional child")
  catch {
    CardinalityError(element_kind~, expected~, actual~, start~, end~, ..) => {
      assert_eq(element_kind, Child)
      assert_eq(expected, AtMostOne)
      inspect(actual, content="2")
      inspect(start, content="0")
      inspect(end, content="5")
    }
  } noraise {
    _ => fail("two children should reject optional cardinality")
  }
  inspect(root.child(other_kind) is Some(_), content="true")
  root.query_children(RawKind(99)).expect_none(message="none")
}

///|
test "ElementQuery is reusable across iter and cardinality checks" {
  let root = CstNode(RawKind(0), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "alpha")),
  ])
  let query = SyntaxNode(root).query_tokens(RawKind(9))
  inspect(query.iter().count(), content="1")
  let first = try! query.expect_one(message="first read")
  let second = try! query.expect_optional(message="second read")
  inspect(first.text(), content="alpha")
  assert_eq(second.map(t => t.text()), Some("alpha"))
}

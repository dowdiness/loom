///|
test "ElementGroup cardinality helpers accept well-shaped groups" {
  // `2`@0-1 `,`@1-2 n73@2-5 — group 0 holds the count token, group 1 the callback node.
  let number_kind = RawKind(71)
  let comma_kind = RawKind(72)
  let callback_kind = RawKind(73)
  let callback = CstNode(callback_kind, [
    CstElement::Token(CstToken::CstToken(RawKind(75), "rev")),
  ])
  let call = SyntaxNode(
    CstNode(RawKind(70), [
      CstElement::Token(CstToken::CstToken(number_kind, "2")),
      CstElement::Token(CstToken::CstToken(comma_kind, ",")),
      CstElement::Node(callback),
    ]),
  )
  let groups = call.split_by(comma_kind)
  inspect(groups.length(), content="2")
  let tok = groups[0].query_tokens(number_kind).expect_one(message="one count")
  inspect(tok.text(), content="2")
  let node = groups[1]
    .query_children(callback_kind)
    .expect_one(message="one callback")
  inspect(node.kind().0, content="73")
  let opt = groups[0]
    .query_tokens(RawKind(99))
    .expect_optional(message="optional missing")
  inspect(opt is None, content="true")
  groups[1].query_tokens(number_kind).expect_none(message="no count")
  let toks = groups[0]
    .query_tokens(number_kind)
    .expect_many(message="at least one count")
  inspect(toks.length(), content="1")
  let nodes = groups[1]
    .query_children(callback_kind)
    .expect_many(message="at least one callback")
  inspect(nodes.length(), content="1")
}

///|
test "ElementGroup query_tokens().required reports the slot span for an empty group" {
  // `2`@0-1 `,`@1-2 ` `@2-3 (trivia) — trailing empty slot is 2..3.
  let number_kind = RawKind(71)
  let comma_kind = RawKind(72)
  let policy = SyntaxPolicy(trivia_kinds=[RawKind(74)])
  let call = SyntaxNode(
    CstNode(
      RawKind(70),
      [
        CstElement::Token(CstToken::CstToken(number_kind, "2")),
        CstElement::Token(CstToken::CstToken(comma_kind, ",")),
        CstElement::Token(CstToken::CstToken(RawKind(74), " ")),
      ],
      policy~,
    ),
  )
  let groups = call.split_by(comma_kind)
  inspect(groups.length(), content="2")
  try
    groups[1].query_tokens(number_kind).expect_one(message="argument 2")
  catch {
    CardinalityError(
      message~,
      node_kind~,
      target_kind~,
      element_kind~,
      expected~,
      actual~,
      start~,
      end~,
    ) => {
      inspect(message, content="argument 2")
      inspect(node_kind.0, content="70")
      inspect(target_kind.0, content="71")
      assert_eq(element_kind, Token)
      assert_eq(expected, ExactlyOne)
      inspect(actual, content="0")
      inspect(start, content="2")
      inspect(end, content="3")
    }
  } noraise {
    _ => fail("empty group must reject required cardinality")
  }
}

///|
/// Checked `.every(count, callback)` projection example: grouping by comma plus
/// group-level cardinality helpers replace hand-rolled separator-offset math
/// and hand-built errors. The group index lives in the projection-supplied
/// message; delimiter tokens may share a group with an argument without
/// disturbing the kind-filtered checks.
fn project_every(
  args : SyntaxNode,
  number_kind~ : RawKind,
  callback_kind~ : RawKind,
  separator~ : RawKind,
) -> (String, SyntaxNode) raise CardinalityError {
  let groups = args.split_by(separator)
  guard groups.length() == 2 else {
    abort("arity validation is projection-owned and out of scope here")
  }
  let count = groups[0]
    .query_tokens(number_kind)
    .expect_one(message="argument 1: expected interval count")
  let callback = groups[1]
    .query_children(callback_kind)
    .expect_one(message="argument 2: expected callback")
  (count.text().to_owned(), callback)
}

///|
test "checked .every(count, callback) example projects well-formed argument lists" {
  // `(`@0-1 `2`@1-2 `,`@2-3 ` `@3-4 n85@4-7 `)`@7-8 — `(2, rev)`.
  let policy = SyntaxPolicy(trivia_kinds=[RawKind(84)])
  let callback = CstNode(
    RawKind(85),
    [CstElement::Token(CstToken::CstToken(RawKind(86), "rev"))],
    policy~,
  )
  let args = SyntaxNode(
    CstNode(
      RawKind(80),
      [
        CstElement::Token(CstToken::CstToken(RawKind(81), "(")),
        CstElement::Token(CstToken::CstToken(RawKind(82), "2")),
        CstElement::Token(CstToken::CstToken(RawKind(83), ",")),
        CstElement::Token(CstToken::CstToken(RawKind(84), " ")),
        CstElement::Node(callback),
        CstElement::Token(CstToken::CstToken(RawKind(87), ")")),
      ],
      policy~,
    ),
  )
  let (count, projected_callback) = project_every(
    args,
    number_kind=RawKind(82),
    callback_kind=RawKind(85),
    separator=RawKind(83),
  )
  inspect(count, content="2")
  inspect(projected_callback.kind().0, content="85")
}

///|
test "checked .every(count, callback) example rejects a missing callback argument" {
  // `(`@0-1 `2`@1-2 `,`@2-3 `)`@3-4 — `(2,)`: group 1 holds only the rparen.
  let args = SyntaxNode(
    CstNode(RawKind(80), [
      CstElement::Token(CstToken::CstToken(RawKind(81), "(")),
      CstElement::Token(CstToken::CstToken(RawKind(82), "2")),
      CstElement::Token(CstToken::CstToken(RawKind(83), ",")),
      CstElement::Token(CstToken::CstToken(RawKind(87), ")")),
    ]),
  )
  try
    project_every(
      args,
      number_kind=RawKind(82),
      callback_kind=RawKind(85),
      separator=RawKind(83),
    )
  catch {
    CardinalityError(
      message~,
      element_kind~,
      expected~,
      actual~,
      start~,
      end~,
      ..
    ) => {
      inspect(message, content="argument 2: expected callback")
      assert_eq(element_kind, Child)
      assert_eq(expected, ExactlyOne)
      inspect(actual, content="0")
      // No callback child: the error falls back to the group span (the rparen).
      inspect(start, content="3")
      inspect(end, content="4")
    }
  } noraise {
    _ => fail("missing callback must be rejected")
  }
}

///|
test "ElementGroup supports direct for .. in iteration" {
  let comma = RawKind(83)
  let ident = RawKind(84)
  let root = CstNode(RawKind(80), [
    CstElement::Token(CstToken(ident, "a")),
    CstElement::Token(CstToken(ident, "b")),
    CstElement::Token(CstToken(comma, ",")),
    CstElement::Token(CstToken(ident, "c")),
  ])
  let groups = SyntaxNode(root).split_by(comma)
  let collected : Array[String] = []
  for elem in groups[0] {
    match elem {
      Token(t) => collected.push(t.text().to_owned())
      Node(_) => ()
    }
  }
  assert_eq(collected, ["a", "b"])
}

///|
test "ElementGroup supports indexing and length" {
  let comma = RawKind(83)
  let ident = RawKind(84)
  let root = CstNode(RawKind(80), [
    CstElement::Token(CstToken(ident, "a")),
    CstElement::Token(CstToken(ident, "b")),
    CstElement::Token(CstToken(comma, ",")),
  ])
  let groups = SyntaxNode(root).split_by(comma)
  assert_eq(groups[0].length(), 2)
  assert_eq(groups[0][0].kind(), ident)
  assert_eq(groups[0][1].kind(), ident)
  assert_eq(groups[1].length(), 0)
}

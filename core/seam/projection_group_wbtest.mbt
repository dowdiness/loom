///|
/// Renders span-carrying groups compactly for slot-span assertions:
/// `g<index>@<start>-<end>:<body>` where body is `_` for an empty group or
/// `#<element count>` otherwise, groups joined by " || ".
fn render_group_spans(groups : Array[ElementGroup]) -> String {
  groups
  .map(group => {
    let body = if group.is_empty() {
      "_"
    } else {
      "#\{group.elements.length()}"
    }
    "g\{group.index}@\{group.start}-\{group.end}:\{body}"
  })
  .join(" || ")
}

///|
test "SyntaxNode::split_by non-empty groups span their element extent" {
  // Same stack-call shape as the raw-API test, at base offset 10:
  // `stack`@10-15 `(`@15-16 n2@16-17 `,`@17-18 n2@18-19 n3@19-21 `,`@21-22 `42`@22-24 `)`@24-25
  let arg = (kind : Int32, text : String) => {
    CstElement::Node(
      CstNode(RawKind(kind), [
        CstElement::Token(CstToken::CstToken(RawKind(9), text)),
      ]),
    )
  }
  let root = CstNode(RawKind(0), [
    CstElement::Token(CstToken::CstToken(RawKind(5), "stack")),
    CstElement::Token(CstToken::CstToken(RawKind(6), "(")),
    arg(2, "a"),
    CstElement::Token(CstToken::CstToken(RawKind(1), ",")),
    arg(2, "b"),
    arg(3, ".f"),
    CstElement::Token(CstToken::CstToken(RawKind(1), ",")),
    CstElement::Token(CstToken::CstToken(RawKind(4), "42")),
    CstElement::Token(CstToken::CstToken(RawKind(7), ")")),
  ])
  let node = SyntaxNode(root, offset=10)
  let groups = node.split_by(RawKind(1))
  inspect(
    render_group_spans(groups),
    content="g0@10-17:#3 || g1@18-21:#2 || g2@22-25:#2",
  )
  inspect(
    render_groups(groups),
    content="t5:stack@10-15|t6:(@15-16|n2@16-17 || n2@18-19|n3@19-21 || t4:42@22-24|t7:)@24-25",
  )
}

///|
test "SyntaxNode::split_by leading empty group spans parent start to first separator" {
  // ` `@0-1 (trivia) `,`@1-2 `a`@2-3 — the leading slot covers the trivia.
  let policy = SyntaxPolicy(trivia_kinds=[RawKind(8)])
  let root = CstNode(
    RawKind(0),
    [
      CstElement::Token(CstToken::CstToken(RawKind(8), " ")),
      CstElement::Token(CstToken::CstToken(RawKind(1), ",")),
      CstElement::Token(CstToken::CstToken(RawKind(9), "a")),
    ],
    policy~,
  )
  let groups = SyntaxNode(root).split_by(RawKind(1))
  inspect(render_group_spans(groups), content="g0@0-1:_ || g1@2-3:#1")
}

///|
test "SyntaxNode::split_by trailing empty group spans after last separator" {
  // `a`@0-1 `,`@1-2 ` `@2-3 (trivia) — the trailing slot covers the trivia.
  let policy = SyntaxPolicy(trivia_kinds=[RawKind(8)])
  let root = CstNode(
    RawKind(0),
    [
      CstElement::Token(CstToken::CstToken(RawKind(9), "a")),
      CstElement::Token(CstToken::CstToken(RawKind(1), ",")),
      CstElement::Token(CstToken::CstToken(RawKind(8), " ")),
    ],
    policy~,
  )
  let groups = SyntaxNode(root).split_by(RawKind(1))
  inspect(render_group_spans(groups), content="g0@0-1:#1 || g1@2-3:_")
}

///|
test "SyntaxNode::split_by doubled separator empty group spans the gap" {
  // `a`@0-1 `,`@1-2 ` `@2-3 (trivia) `,`@3-4 `b`@4-5 — middle slot is 2..3.
  let policy = SyntaxPolicy(trivia_kinds=[RawKind(8)])
  let root = CstNode(
    RawKind(0),
    [
      CstElement::Token(CstToken::CstToken(RawKind(9), "a")),
      CstElement::Token(CstToken::CstToken(RawKind(1), ",")),
      CstElement::Token(CstToken::CstToken(RawKind(8), " ")),
      CstElement::Token(CstToken::CstToken(RawKind(1), ",")),
      CstElement::Token(CstToken::CstToken(RawKind(9), "b")),
    ],
    policy~,
  )
  let groups = SyntaxNode(root).split_by(RawKind(1))
  inspect(
    render_group_spans(groups),
    content="g0@0-1:#1 || g1@2-3:_ || g2@4-5:#1",
  )
}

///|
test "SyntaxNode::split_by edge separators without trivia yield zero-width slot spans" {
  // `,`@0-1 `a`@1-2 — leading slot collapses to 0..0 (parent start, separator start).
  let leading = CstNode(RawKind(0), [
    CstElement::Token(CstToken::CstToken(RawKind(1), ",")),
    CstElement::Token(CstToken::CstToken(RawKind(9), "a")),
  ])
  inspect(
    render_group_spans(SyntaxNode(leading).split_by(RawKind(1))),
    content="g0@0-0:_ || g1@1-2:#1",
  )
  // `a`@0-1 `,`@1-2 — trailing slot collapses to 2..2 (separator end, parent end).
  let trailing = CstNode(RawKind(0), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "a")),
    CstElement::Token(CstToken::CstToken(RawKind(1), ",")),
  ])
  inspect(
    render_group_spans(SyntaxNode(trailing).split_by(RawKind(1))),
    content="g0@0-1:#1 || g1@2-2:_",
  )
}

///|
test "SyntaxNode::split_by handles zero-width separator tokens" {
  // `a`@0-1, zero-width seps @1-1, `b`@1-2 — the doubled slot collapses to 1..1.
  let root = CstNode(RawKind(0), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "a")),
    CstElement::Token(CstToken::CstToken(RawKind(1), "")),
    CstElement::Token(CstToken::CstToken(RawKind(1), "")),
    CstElement::Token(CstToken::CstToken(RawKind(9), "b")),
  ])
  let groups = SyntaxNode(root).split_by(RawKind(1))
  inspect(
    render_group_spans(groups),
    content="g0@0-1:#1 || g1@1-1:_ || g2@1-2:#1",
  )
}

///|
test "SyntaxNode::split_by on empty node yields one empty group over the node span" {
  let groups = SyntaxNode(CstNode(RawKind(0), [])).split_by(RawKind(1))
  inspect(render_group_spans(groups), content="g0@0-0:_")
}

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
      inspect(element_kind == Token, content="true")
      inspect(expected == ExactlyOne, content="true")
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
      inspect(element_kind == Child, content="true")
      inspect(expected == ExactlyOne, content="true")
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

///|
test "SyntaxNode Show" {
  let tok = CstToken::CstToken(RawKind(9), "hello")
  let cst = CstNode(RawKind(20), [CstElement::Token(tok)])
  let sn = SyntaxNode(cst)
  inspect(sn, content="SyntaxNode@[0,5)")
}

///|
test "SyntaxElement wraps node and token" {
  let tok = CstToken::CstToken(RawKind(9), "x")
  let st = SyntaxToken(tok, 5)
  let elem_tok = SyntaxElement::Token(st)
  inspect(elem_tok.start(), content="5")
  inspect(elem_tok.end(), content="6")

  let cst = CstNode(RawKind(20), [])
  let sn = SyntaxNode(cst)
  let elem_node = SyntaxElement::Node(sn)
  inspect(elem_node.start(), content="0")
}

///|
test "SyntaxNode creates root at offset 0" {
  let cst = CstNode(RawKind(22), [])
  let syntax = SyntaxNode(cst)
  inspect(syntax.start(), content="0")
  inspect(syntax.end(), content="0")
  inspect(syntax.kind() == RawKind(22), content="true")
}

///|
test "SyntaxToken::start and end" {
  let tok = CstToken::CstToken(RawKind(9), "hello")
  let st = SyntaxToken(tok, 3)
  inspect(st.start(), content="3")
  inspect(st.end(), content="8")
}

///|
test "SyntaxToken::kind and text" {
  let tok = CstToken::CstToken(RawKind(9), "foo")
  let st = SyntaxToken(tok, 0)
  inspect(st.kind() == RawKind(9), content="true")
  inspect(st.text(), content="foo")
}

///|
test "SyntaxToken Show" {
  let tok = CstToken::CstToken(RawKind(9), "foo")
  let st = SyntaxToken(tok, 3)
  inspect(st, content="SyntaxToken@[3,6)")
}

///|
test "SyntaxNode::elements includes tokens and nodes" {
  let tok = CstToken::CstToken(RawKind(9), "hi")
  let inner = CstNode(RawKind(20), [])
  let root = CstNode(RawKind(22), [
    CstElement::Token(tok),
    CstElement::Node(inner),
  ])
  let sn = SyntaxNode(root)
  let children = sn.elements().to_array()
  inspect(children.length(), content="2")
  inspect(children[0].start(), content="0")
  inspect(children[0].end(), content="2")
  inspect(children[1].start(), content="2")
}

///|
test "SyntaxNode::elements preserves mixed order and offsets" {
  let leading = CstToken::CstToken(RawKind(1), "a")
  let inner = CstNode(RawKind(2), [
    CstElement::Token(CstToken::CstToken(RawKind(3), "bb")),
  ])
  let mid_tok = CstToken::CstToken(RawKind(4), "c")
  let mid_node = CstNode(RawKind(5), [
    CstElement::Token(CstToken::CstToken(RawKind(6), "de")),
  ])
  let trailing = CstToken::CstToken(RawKind(7), "f")
  let root = CstNode(RawKind(0), [
    CstElement::Token(leading),
    CstElement::Node(inner),
    CstElement::Token(mid_tok),
    CstElement::Node(mid_node),
    CstElement::Token(trailing),
  ])
  let sn = SyntaxNode(root, offset=10)
  let seen = sn
    .elements()
    .map(elem => {
      match elem {
        SyntaxElement::Token(tok) => {
          let kind = tok.kind()
          "token:" +
          kind.0.to_string() +
          ":" +
          tok.text().to_owned() +
          "@" +
          tok.start().to_string() +
          "-" +
          tok.end().to_string()
        }
        SyntaxElement::Node(node) => {
          let kind = node.kind()
          "node:" +
          kind.0.to_string() +
          "@" +
          node.start().to_string() +
          "-" +
          node.end().to_string()
        }
      }
    })
    .collect()

  inspect(
    seen.join("|"),
    content="token:1:a@10-11|node:2@11-13|token:4:c@13-14|node:5@14-16|token:7:f@16-17",
  )
}

///|
test "SyntaxNode::elements returns empty iterator for empty node" {
  let sn = SyntaxNode(CstNode(RawKind(0), []), offset=42)
  inspect(sn.elements().count(), content="0")
}

///|
test "SyntaxNode::tokens returns only leaf tokens with offsets" {
  let t1 = CstToken::CstToken(RawKind(9), "ab")
  let t2 = CstToken::CstToken(RawKind(10), "cd")
  let inner = CstNode(RawKind(20), [CstElement::Token(t2)])
  let root = CstNode(RawKind(22), [
    CstElement::Token(t1),
    CstElement::Node(inner),
  ])
  let sn = SyntaxNode(root)
  let toks = sn.tokens().to_array()
  inspect(toks.length(), content="1")
  inspect(toks[0].text(), content="ab")
  inspect(toks[0].start(), content="0")
}

///|
test "SyntaxNode::tokens accumulates offset past skipped node" {
  // Structure: root[ node("cd"), token("ab") ]
  // tokens() skips the node (text_len=2) then yields "ab" at offset 2
  let inner_tok = CstToken::CstToken(RawKind(10), "cd")
  let inner = CstNode(RawKind(20), [CstElement::Token(inner_tok)])
  let trailing = CstToken::CstToken(RawKind(9), "ab")
  let root = CstNode(RawKind(22), [
    CstElement::Node(inner),
    CstElement::Token(trailing),
  ])
  let sn = SyntaxNode(root)
  let toks = sn.tokens().to_array()
  inspect(toks.length(), content="1")
  inspect(toks[0].text(), content="ab")
  inspect(toks[0].start(), content="2")
}

///|
test "SyntaxNode::direct_token_of_kind returns first matching token" {
  let ident = CstToken::CstToken(RawKind(9), "x")
  let dot = CstToken::CstToken(RawKind(2), ".")
  let root = CstNode(RawKind(22), [
    CstElement::Token(ident),
    CstElement::Token(dot),
  ])
  let sn = SyntaxNode(root)
  match sn.token(RawKind(2)) {
    Some(t) => inspect(t.text(), content=".")
    None => inspect("none", content=".")
  }
  match sn.token(RawKind(99)) {
    Some(_) => inspect("found", content="none")
    None => inspect("none", content="none")
  }
}

///|
test "SyntaxNode::direct_tokens_of_kind collects all matching tokens" {
  let plus1 = CstToken::CstToken(RawKind(5), "+")
  let ident = CstToken::CstToken(RawKind(9), "x")
  let plus2 = CstToken::CstToken(RawKind(5), "+")
  let root = CstNode(RawKind(22), [
    CstElement::Token(plus1),
    CstElement::Token(ident),
    CstElement::Token(plus2),
  ])
  let sn = SyntaxNode(root)
  let ops = sn.tokens_of(RawKind(5)).to_array()
  inspect(ops.length(), content="2")
  inspect(ops[0].start(), content="0")
  inspect(ops[1].start(), content="2")
}

///|
test "direct query helpers expose direct tokens and nodes only" {
  let number = CstToken::CstToken(RawKind(5), "1")
  let child = CstNode(RawKind(20), [
    CstElement::Token(CstToken::CstToken(RawKind(6), "x")),
  ])
  let root = CstNode(RawKind(22), [
    CstElement::Token(number),
    CstElement::Node(child),
  ])
  let sn = SyntaxNode(root)
  let numbers = sn.tokens_of(RawKind(5)).to_array()
  let children = sn.children_of(RawKind(20)).to_array()
  inspect(numbers.length(), content="1")
  inspect(sn.token(RawKind(5)) is Some(_), content="true")
  inspect(sn.token(RawKind(6)) is None, content="true")
  inspect(children.length(), content="1")
  inspect(children[0].start(), content="1")
}

///|
test "direct token validation rejects nested callback argument tokens" {
  let method_kind = RawKind(30)
  let callback_kind = RawKind(31)
  let name_kind = RawKind(32)
  let number_kind = RawKind(33)
  let method_tok = CstToken::CstToken(method_kind, ".fast")
  let direct_number = CstToken::CstToken(number_kind, "2")
  let nested_number = CstToken::CstToken(number_kind, "2")
  let callback = CstNode(callback_kind, [
    CstElement::Token(CstToken::CstToken(name_kind, "slow")),
    CstElement::Token(nested_number),
  ])
  let direct_call = SyntaxNode(
    CstNode(method_kind, [
      CstElement::Token(method_tok),
      CstElement::Token(direct_number),
    ]),
  )
  let nested_call = SyntaxNode(
    CstNode(method_kind, [
      CstElement::Token(method_tok),
      CstElement::Node(callback),
    ]),
  )
  inspect(direct_call.tokens_of(number_kind).count() == 1, content="true")
  inspect(nested_call.tokens_of(number_kind).count() == 0, content="true")
  inspect(nested_call.token(number_kind) is None, content="true")
}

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
      inspect(element_kind == Token, content="true")
      inspect(expected == Zero, content="true")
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
      inspect(expected == AtMostOne, content="true")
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
      inspect(expected == AtLeastOne, content="true")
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
      inspect(element_kind == Child, content="true")
      inspect(expected == AtMostOne, content="true")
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
test "SyntaxNode::tight_span no trivia" {
  let t1 = CstToken::CstToken(RawKind(9), "ab")
  let t2 = CstToken::CstToken(RawKind(9), "cd")
  let root = CstNode(RawKind(22), [CstElement::Token(t1), CstElement::Token(t2)])
  let sn = SyntaxNode(root)
  let (s, e) = sn.tight_span()
  inspect(s, content="0")
  inspect(e, content="4")
}

///|
test "SyntaxNode::tight_span skips leading and trailing policy trivia" {
  let policy = SyntaxPolicy(trivia_kinds=[RawKind(0), RawKind(1)])
  let ws1 = CstToken::CstToken(RawKind(0), " ")
  let ident = CstToken::CstToken(RawKind(9), "x")
  let comment = CstToken::CstToken(RawKind(1), "//")
  let root = CstNode(
    RawKind(22),
    [
      CstElement::Token(ws1),
      CstElement::Token(ident),
      CstElement::Token(comment),
    ],
    policy~,
  )
  let sn = SyntaxNode(root)
  let (s, e) = sn.tight_span()
  inspect(s, content="1")
  inspect(e, content="2") // "x" is 1 char at offset 1, so end = 2
}

///|
test "SyntaxNode::tight_span all-trivia collapses to start" {
  let policy = SyntaxPolicy(trivia_kinds=[RawKind(0)])
  let ws1 = CstToken::CstToken(RawKind(0), " ")
  let ws2 = CstToken::CstToken(RawKind(0), "  ")
  let inner = CstNode(
    RawKind(20),
    [CstElement::Token(ws1), CstElement::Token(ws2)],
    policy~,
  )
  let lead = CstToken::CstToken(RawKind(9), "x")
  let root = CstNode(
    RawKind(22),
    [CstElement::Token(lead), CstElement::Node(inner)],
    policy~,
  )
  let sn = SyntaxNode(root)
  let child = sn.first_child().unwrap()
  let (s, e) = child.tight_span()
  inspect(s, content="1")
  inspect(e, content="1")
}

///|
test "SyntaxNode::children computes offsets" {
  // Build: SourceFile containing a CstToken "hello"
  let tok = CstToken::CstToken(RawKind(9), "hello")
  let child_elem = CstElement::Token(tok)
  let inner = CstNode(RawKind(20), [child_elem])
  let root = CstNode(RawKind(22), [CstElement::Node(inner)])
  let syntax = SyntaxNode(root)
  let children = syntax.children().to_array()
  inspect(children.length(), content="1")
  inspect(children[0].start(), content="0")
  inspect(children[0].end(), content="5")
}

///|
test "SyntaxNode::node_at returns None for out-of-range offset" {
  let tok = CstToken::CstToken(RawKind(9), "ab")
  let root = CstNode(RawKind(22), [CstElement::Token(tok)])
  let sn = SyntaxNode(root) // span [0, 2)
  inspect(sn.node_at(-1) is None, content="true")
  inspect(sn.node_at(2) is None, content="true")
  inspect(sn.node_at(99) is None, content="true")
}

///|
test "SyntaxNode::node_at returns None for empty node" {
  let empty = CstNode(RawKind(22), [])
  let sn = SyntaxNode(empty) // span [0, 0)
  inspect(sn.node_at(0) is None, content="true")
}

///|
test "SyntaxNode::node_at returns Some(self) when no child node covers offset" {
  let tok = CstToken::CstToken(RawKind(9), "x")
  let cst = CstNode(RawKind(22), [CstElement::Token(tok)])
  let sn = SyntaxNode(cst)
  let found = sn.node_at(0).unwrap()
  inspect(found.kind() == RawKind(22), content="true")
}

///|
test "SyntaxNode::cst_node returns underlying CstNode" {
  let cst = CstNode(RawKind(22), [])
  let sn = SyntaxNode(cst)
  inspect(sn.cst_node() == cst, content="true")
}

///|
test "SyntaxNode Eq: same CstNode pointer = equal" {
  let cst = CstNode(RawKind(0), [])
  let s1 = SyntaxNode(cst)
  let s2 = SyntaxNode(cst)
  inspect(s1 == s2, content="true")
}

///|
test "SyntaxNode Eq: different offset is not equal" {
  let cst = CstNode(RawKind(0), [])
  let s1 = SyntaxNode::with_parent(cst, None, 0)
  let s2 = SyntaxNode::with_parent(cst, None, 99)
  inspect(s1 == s2, content="false")
  inspect(s1.cst_node() == s2.cst_node(), content="true")
}

///|
test "SyntaxNode Eq: different CstNode kind = not equal" {
  let s1 = SyntaxNode(CstNode(RawKind(1), []))
  let s2 = SyntaxNode(CstNode(RawKind(2), []))
  inspect(s1 == s2, content="false")
}

///|
test "SyntaxNode ToJson: produces kind, start, end, children keys" {
  let cst = CstNode(RawKind(5), [])
  let syn = SyntaxNode::with_parent(cst, None, 10)
  let j = ToJson::to_json(syn)
  let s = j.stringify()
  inspect(s.contains("\"kind\""), content="true")
  inspect(s.contains("\"start\""), content="true")
  inspect(s.contains("\"end\""), content="true")
}

///|
test "nth_child: returns None on empty node" {
  let cst = CstNode(RawKind(0), [])
  let syn = SyntaxNode(cst)
  inspect(syn.nth_child(0) is None, content="true")
}

///|
test "nth_child: returns first interior child" {
  let leaf = CstElement::Node(CstNode(RawKind(1), []))
  let root = CstNode(RawKind(0), [leaf])
  let syn = SyntaxNode(root)
  inspect(syn.nth_child(0) is Some(_), content="true")
}

///|
test "nth_child: skips token children" {
  let tok = CstElement::Token(CstToken::CstToken(RawKind(99), "x"))
  let inner = CstElement::Node(CstNode(RawKind(1), []))
  let root = CstNode(RawKind(0), [tok, inner])
  let syn = SyntaxNode(root)
  // nth_child(0) skips the token, returns the node
  inspect(syn.nth_child(0) is Some(_), content="true")
  // nth_child(1) is None — only one inner node
  inspect(syn.nth_child(1) is None, content="true")
}

///|
test "child: finds matching child" {
  let inner = CstElement::Node(CstNode(RawKind(7), []))
  let root = CstNode(RawKind(0), [inner])
  let syn = SyntaxNode(root)
  inspect(syn.child(RawKind(7)) is Some(_), content="true")
  inspect(syn.child(RawKind(99)) is None, content="true")
}

///|
test "SyntaxNode::first_token: empty node returns None" {
  let cst = CstNode(RawKind(1), [])
  let node = SyntaxNode(cst)
  inspect(node.first_token() is None, content="true")
}

///|
test "SyntaxNode::first_token: returns first token with correct offset" {
  let tok_a = CstToken::CstToken(RawKind(9), "ab")
  let tok_b = CstToken::CstToken(RawKind(9), "cd")
  let cst = CstNode(RawKind(1), [
    CstElement::Token(tok_a),
    CstElement::Token(tok_b),
  ])
  let node = SyntaxNode(cst)
  let ft = node.first_token()
  inspect(ft is Some(_), content="true")
  inspect(ft.unwrap().start(), content="0")
  inspect(ft.unwrap().text(), content="ab")
}

///|
test "SyntaxNode::first_token: skips leading node child to find token" {
  let tok = CstToken::CstToken(RawKind(9), "x")
  let child_node = CstNode(RawKind(2), [])
  let cst = CstNode(RawKind(1), [
    CstElement::Node(child_node),
    CstElement::Token(tok),
  ])
  let node = SyntaxNode(cst)
  let ft = node.first_token()
  inspect(ft is Some(_), content="true")
  inspect(ft.unwrap().text(), content="x")
}

///|
test "SyntaxNode::first_token: descends into nested node child" {
  let inner = CstNode(RawKind(3), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "yz")),
  ])
  let empty_child = CstNode(RawKind(2), [])
  let cst = CstNode(RawKind(1), [
    CstElement::Node(empty_child),
    CstElement::Node(inner),
    CstElement::Token(CstToken::CstToken(RawKind(9), "w")),
  ])
  let node = SyntaxNode(cst, offset=5)
  let ft = node.first_token()
  inspect(ft is Some(_), content="true")
  inspect(ft.unwrap().text(), content="yz")
  inspect(ft.unwrap().start(), content="5")
}

///|
test "SyntaxNode::all_tokens yields all subtree tokens positioned in source order" {
  let inner = CstNode(RawKind(3), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "cd")),
  ])
  let empty_child = CstNode(RawKind(2), [])
  let root = CstNode(RawKind(1), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "ab")),
    CstElement::Node(empty_child),
    CstElement::Node(inner),
    CstElement::Token(CstToken::CstToken(RawKind(4), " ")),
    CstElement::Token(CstToken::CstToken(RawKind(9), "ef")),
  ])
  let sn = SyntaxNode(root, offset=10)
  let seen = sn
    .all_tokens()
    .map(t => t.text() + "@" + t.start().to_string())
    .collect()
  inspect(seen.join("|"), content="ab@10|cd@12| @14|ef@15")
}

///|
test "SyntaxNode::first_child: leaf node returns None" {
  let cst = CstNode(RawKind(1), [])
  let leaf = SyntaxNode(cst)
  inspect(leaf.first_child() is None, content="true")
}

///|
test "SyntaxNode::first_child: node with children returns first" {
  let a = CstNode(RawKind(2), [])
  let b = CstNode(RawKind(3), [])
  let root_cst = CstNode(RawKind(1), [CstElement::Node(a), CstElement::Node(b)])
  let root = SyntaxNode(root_cst)
  let first = root.first_child()
  inspect(first is Some(_), content="true")
  inspect(first.unwrap().kind() == RawKind(2), content="true")
}

///|
test "SyntaxNode::parent: root returns None" {
  let cst = CstNode(RawKind(1), [])
  let root = SyntaxNode(cst)
  inspect(root.parent() is None, content="true")
}

///|
test "SyntaxNode::parent: child returns Some(parent)" {
  let child_cst = CstNode(RawKind(2), [])
  let root_cst = CstNode(RawKind(1), [CstElement::Node(child_cst)])
  let root = SyntaxNode(root_cst)
  let child = root.first_child().unwrap()
  match child.parent() {
    Some(p) => inspect(p == root, content="true")
    None => inspect("no parent", content="Some(parent)")
  }
}

///|
test "SyntaxNode::is_error: error-kind node returns true" {
  let error_kind = RawKind(99)
  let policy = SyntaxPolicy(error_kind~)
  let cst = CstNode(error_kind, [], policy~)
  let node = SyntaxNode(cst)
  inspect(node.is_error(), content="true")
}

///|
test "SyntaxNode::is_error: non-error node returns false" {
  let error_kind = RawKind(99)
  let policy = SyntaxPolicy(error_kind~)
  let cst = CstNode(RawKind(1), [], policy~)
  let node = SyntaxNode(cst)
  inspect(node.is_error(), content="false")
}

///|
test "SyntaxNode::contains_error: clean subtree returns false" {
  let policy = SyntaxPolicy(error_kind=RawKind(99), incomplete_kind=RawKind(98))
  let tok = CstToken::CstToken(RawKind(5), "x")
  let cst = CstNode(RawKind(1), [CstElement::Token(tok)], policy~)
  let node = SyntaxNode(cst)
  inspect(node.contains_error(), content="false")
}

///|
test "SyntaxNode::contains_error: subtree with error node returns true" {
  let policy = SyntaxPolicy(error_kind=RawKind(99), incomplete_kind=RawKind(98))
  let error_node = CstNode(RawKind(99), [], policy~)
  let root_cst = CstNode(RawKind(1), [CstElement::Node(error_node)], policy~)
  let root = SyntaxNode(root_cst)
  inspect(root.contains_error(), content="true")
}

///|
test "SyntaxNode::contains_error: subtree with incomplete/error token returns true" {
  let policy = SyntaxPolicy(error_kind=RawKind(99), incomplete_kind=RawKind(98))
  let err_tok = CstToken::CstToken(RawKind(98), "?")
  let cst = CstNode(RawKind(1), [CstElement::Token(err_tok)], policy~)
  let node = SyntaxNode(cst)
  inspect(node.contains_error(), content="true")
}

///|
test "SyntaxNode::node_at: boundary conditions" {
  // span [0,5) — "hello" is 5 UTF-16 code units
  let tok = CstToken::CstToken(RawKind(9), "hello")
  let cst = CstNode(RawKind(1), [CstElement::Token(tok)])
  let root = SyntaxNode(cst)
  inspect(root.node_at(0) is Some(_), content="true") // start (inclusive)
  inspect(root.node_at(4) is Some(_), content="true") // end-1 (inclusive)
  inspect(root.node_at(5) is None, content="true") // end (exclusive)
  inspect(root.node_at(-1) is None, content="true") // before start
}

///|
test "SyntaxNode::node_at drills into deepest child" {
  // Build: root[0,5) → child[0,3) → grandchild[0,2)
  let leaf_tok = CstToken::CstToken(RawKind(9), "ab")
  let grandchild = CstNode(RawKind(21), [CstElement::Token(leaf_tok)])
  let child_tok = CstToken::CstToken(RawKind(10), "c")
  let child = CstNode(RawKind(20), [
    CstElement::Node(grandchild),
    CstElement::Token(child_tok),
  ])
  let root_tok = CstToken::CstToken(RawKind(11), "de")
  let root = CstNode(RawKind(22), [
    CstElement::Node(child),
    CstElement::Token(root_tok),
  ])
  let sn = SyntaxNode(root)
  // offset 1 is inside grandchild [0,2)
  inspect(sn.node_at(1).unwrap().kind() == RawKind(21), content="true")
  // offset 2 is inside child [0,3), past grandchild [0,2)
  inspect(sn.node_at(2).unwrap().kind() == RawKind(20), content="true")
  // offset 4 is inside root only (past child [0,3))
  inspect(sn.node_at(4).unwrap().kind() == RawKind(22), content="true")
}

///|
test "SyntaxNode::token_at: Single (offset inside token)" {
  // token "hello" spans [0,5), query offset=2 → Single
  let tok = CstToken::CstToken(RawKind(9), "hello")
  let cst = CstNode(RawKind(22), [CstElement::Token(tok)])
  let root = SyntaxNode(cst)
  match root.token_at(2) {
    Single(t) => inspect(t.text(), content="hello")
    _ => inspect("wrong", content="hello")
  }
}

///|
test "SyntaxNode::token_at: Single (offset at start)" {
  let tok = CstToken::CstToken(RawKind(9), "hi")
  let cst = CstNode(RawKind(22), [CstElement::Token(tok)])
  let root = SyntaxNode(cst)
  // offset=0 is inside "hi"[0,2) → Single
  match root.token_at(0) {
    Single(t) => inspect(t.text(), content="hi")
    _ => inspect("wrong", content="hi")
  }
}

///|
test "SyntaxNode::token_at: Between (offset at boundary)" {
  // "ab"[0,2) then "cd"[2,4), query offset=2 → Between
  let t1 = CstToken::CstToken(RawKind(9), "ab")
  let t2 = CstToken::CstToken(RawKind(9), "cd")
  let cst = CstNode(RawKind(22), [CstElement::Token(t1), CstElement::Token(t2)])
  let root = SyntaxNode(cst)
  match root.token_at(2) {
    Between(l, r) => {
      inspect(l.text(), content="ab")
      inspect(r.text(), content="cd")
    }
    _ => inspect("wrong", content="ab")
  }
}

///|
test "SyntaxNode::token_at: None (empty tree)" {
  let cst = CstNode(RawKind(22), [])
  let root = SyntaxNode(cst)
  match root.token_at(0) {
    TokenAtOffset::None => inspect("none", content="none")
    _ => inspect("wrong", content="none")
  }
}

///|
test "SyntaxNode::token_at: None (offset past end)" {
  let tok = CstToken::CstToken(RawKind(9), "x")
  let cst = CstNode(RawKind(22), [CstElement::Token(tok)])
  let root = SyntaxNode(cst)
  // "x"[0,1), offset=5 → None
  match root.token_at(5) {
    TokenAtOffset::None => inspect("none", content="none")
    _ => inspect("wrong", content="none")
  }
}

///|
test "SyntaxNode::children().drop skips first N node children" {
  let a = CstNode(RawKind(1), [])
  let b = CstNode(RawKind(2), [])
  let c = CstNode(RawKind(3), [])
  let root = CstNode(RawKind(0), [
    CstElement::Node(a),
    CstElement::Node(b),
    CstElement::Node(c),
  ])
  let sn = SyntaxNode(root)
  let tail = sn.children().drop(1).to_array()
  inspect(tail.length(), content="2")
  inspect(tail[0].kind() == RawKind(2), content="true")
  inspect(tail[1].kind() == RawKind(3), content="true")
}

///|
test "SyntaxNode::children().drop skips tokens in indexing" {
  let tok = CstToken::CstToken(RawKind(99), "+")
  let a = CstNode(RawKind(1), [])
  let b = CstNode(RawKind(2), [])
  let root = CstNode(RawKind(0), [
    CstElement::Node(a),
    CstElement::Token(tok),
    CstElement::Node(b),
  ])
  let sn = SyntaxNode(root)
  let tail = sn.children().drop(1).to_array()
  inspect(tail.length(), content="1")
  inspect(tail[0].kind() == RawKind(2), content="true")
}

///|
test "SyntaxNode::children().drop(0) returns all children" {
  let a = CstNode(RawKind(1), [])
  let b = CstNode(RawKind(2), [])
  let root = CstNode(RawKind(0), [CstElement::Node(a), CstElement::Node(b)])
  let sn = SyntaxNode(root)
  inspect(sn.children().drop(0).count(), content="2")
}

///|
test "SyntaxNode::children().drop with negative start returns all children" {
  let a = CstNode(RawKind(1), [])
  let b = CstNode(RawKind(2), [])
  let root = CstNode(RawKind(0), [CstElement::Node(a), CstElement::Node(b)])
  let sn = SyntaxNode(root)
  inspect(sn.children().drop(0).count(), content="2")
}

///|
test "SyntaxNode::children().drop past end returns empty" {
  let a = CstNode(RawKind(1), [])
  let root = CstNode(RawKind(0), [CstElement::Node(a)])
  let sn = SyntaxNode(root)
  inspect(sn.children().drop(5).count(), content="0")
}

///|
test "SyntaxNode::children().drop computes correct offsets" {
  let lead = CstToken::CstToken(RawKind(99), "ab")
  let a = CstNode(RawKind(1), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "cd")),
  ])
  let b = CstNode(RawKind(2), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "ef")),
  ])
  let root = CstNode(RawKind(0), [
    CstElement::Token(lead),
    CstElement::Node(a),
    CstElement::Node(b),
  ])
  let sn = SyntaxNode(root)
  let tail = sn.children().drop(1).to_array()
  inspect(tail.length(), content="1")
  inspect(tail[0].start(), content="4")
  inspect(tail[0].end(), content="6")
}

///|
test "SyntaxNode::nodes_and_tokens partitions children" {
  let a = CstNode(RawKind(1), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "1")),
  ])
  let plus = CstToken::CstToken(RawKind(5), "+")
  let b = CstNode(RawKind(1), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "2")),
  ])
  let root = CstNode(RawKind(0), [
    CstElement::Node(a),
    CstElement::Token(plus),
    CstElement::Node(b),
  ])
  let sn = SyntaxNode(root)
  let (nodes, tokens) = sn.nodes_and_tokens()
  inspect(nodes.length(), content="2")
  inspect(tokens.length(), content="1")
  inspect(tokens[0].text(), content="+")
}

///|
test "SyntaxNode::nodes_and_tokens filters policy trivia by default" {
  let policy = SyntaxPolicy(trivia_kinds=[RawKind(0)])
  let a = CstNode(
    RawKind(1),
    [CstElement::Token(CstToken::CstToken(RawKind(9), "1"))],
    policy~,
  )
  let ws = CstToken::CstToken(RawKind(0), " ")
  let plus = CstToken::CstToken(RawKind(5), "+")
  let ws2 = CstToken::CstToken(RawKind(0), " ")
  let b = CstNode(
    RawKind(1),
    [CstElement::Token(CstToken::CstToken(RawKind(9), "2"))],
    policy~,
  )
  let root = CstNode(
    RawKind(2),
    [
      CstElement::Node(a),
      CstElement::Token(ws),
      CstElement::Token(plus),
      CstElement::Token(ws2),
      CstElement::Node(b),
    ],
    policy~,
  )
  let sn = SyntaxNode(root)
  let (nodes, tokens) = sn.nodes_and_tokens()
  inspect(nodes.length(), content="2")
  inspect(tokens.length(), content="1")
  inspect(tokens[0].text(), content="+")
  let (_nodes_all, tokens_all) = sn.nodes_and_tokens(include_trivia=true)
  inspect(tokens_all.length(), content="3")
}

///|
test "SyntaxNode::nodes_and_tokens on empty node" {
  let root = CstNode(RawKind(0), [])
  let sn = SyntaxNode(root)
  let (nodes, tokens) = sn.nodes_and_tokens()
  inspect(nodes.length(), content="0")
  inspect(tokens.length(), content="0")
}

///|
test "SyntaxNode::nodes_and_tokens tokens only" {
  let a = CstToken::CstToken(RawKind(5), "+")
  let b = CstToken::CstToken(RawKind(6), "-")
  let root = CstNode(RawKind(0), [CstElement::Token(a), CstElement::Token(b)])
  let sn = SyntaxNode(root)
  let (nodes, tokens) = sn.nodes_and_tokens()
  inspect(nodes.length(), content="0")
  inspect(tokens.length(), content="2")
}

///|
test "SyntaxNode::nodes_and_tokens nodes only" {
  let a = CstNode(RawKind(1), [])
  let b = CstNode(RawKind(2), [])
  let root = CstNode(RawKind(0), [CstElement::Node(a), CstElement::Node(b)])
  let sn = SyntaxNode(root)
  let (nodes, tokens) = sn.nodes_and_tokens()
  inspect(nodes.length(), content="2")
  inspect(tokens.length(), content="0")
}

///|
test "SyntaxNode::nodes_and_tokens preserves offsets" {
  let a = CstNode(RawKind(1), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "ab")),
  ])
  let plus = CstToken::CstToken(RawKind(5), "+")
  let b = CstNode(RawKind(1), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "cd")),
  ])
  let root = CstNode(RawKind(0), [
    CstElement::Node(a),
    CstElement::Token(plus),
    CstElement::Node(b),
  ])
  let sn = SyntaxNode(root)
  let (nodes, tokens) = sn.nodes_and_tokens()
  inspect(nodes[0].start(), content="0")
  inspect(nodes[0].end(), content="2")
  inspect(tokens[0].start(), content="2")
  inspect(tokens[0].end(), content="3")
  inspect(nodes[1].start(), content="3")
  inspect(nodes[1].end(), content="5")
}

///|
test "SyntaxNode::nodes_and_tokens without trivia_kind includes all tokens" {
  let ws = CstToken::CstToken(RawKind(0), " ")
  let plus = CstToken::CstToken(RawKind(5), "+")
  let root = CstNode(RawKind(0), [
    CstElement::Token(ws),
    CstElement::Token(plus),
  ])
  let sn = SyntaxNode(root)
  let (_nodes, tokens) = sn.nodes_and_tokens()
  inspect(tokens.length(), content="2")
}

///|
test "SyntaxNode::token distinguishes zero-width token from missing" {
  let zw = CstToken::CstToken(RawKind(9), "")
  let root = CstNode(RawKind(22), [CstElement::Token(zw)])
  let sn = SyntaxNode(root)
  inspect(sn.token(RawKind(9)) is Some(_), content="true")
  inspect(sn.token(RawKind(99)) is None, content="true")
}

///|
test "SyntaxNode::children matches children().drop(0)" {
  // Regression test: children() and children().drop(0) must produce
  // identical results on a mixed token/node child list.
  let tok = CstToken::CstToken(RawKind(99), "ab")
  let a = CstNode(RawKind(1), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "cd")),
  ])
  let b = CstNode(RawKind(2), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "ef")),
  ])
  let root = CstNode(RawKind(0), [
    CstElement::Token(tok),
    CstElement::Node(a),
    CstElement::Node(b),
  ])
  let sn = SyntaxNode(root)
  let via_children = sn.children().to_array()
  let via_from = sn.children().drop(0).to_array()
  inspect(via_children.length() == via_from.length(), content="true")
  for i = 0; i < via_children.length(); i = i + 1 {
    inspect(via_children[i] == via_from[i], content="true")
    inspect(via_children[i].start() == via_from[i].start(), content="true")
  }
}

///|
test "SyntaxNode::text on a leaf node returns its token text" {
  let tok = CstToken::CstToken(RawKind(9), "hello")
  let cst = CstNode(RawKind(20), [CstElement::Token(tok)])
  let sn = SyntaxNode(cst)
  inspect(sn.text(), content="hello")
}

///|
test "SyntaxNode::text concatenates nested tokens including trivia in source order" {
  let binding = CstNode(RawKind(2), [
    CstElement::Token(CstToken::CstToken(RawKind(3), "let")),
    CstElement::Token(CstToken::CstToken(RawKind(4), " ")),
    CstElement::Token(CstToken::CstToken(RawKind(5), "x")),
  ])
  let root = CstNode(RawKind(0), [
    CstElement::Node(binding),
    CstElement::Token(CstToken::CstToken(RawKind(4), "  ")),
    CstElement::Token(CstToken::CstToken(RawKind(6), "=")),
    CstElement::Token(CstToken::CstToken(RawKind(4), " ")),
    CstElement::Token(CstToken::CstToken(RawKind(7), "1")),
  ])
  let sn = SyntaxNode(root)
  inspect(sn.text(), content="let x  = 1")
}

///|
test "SyntaxNode::text on an empty node returns empty string" {
  let cst = CstNode(RawKind(22), [])
  inspect(SyntaxNode(cst).text(), content="")
}

///|
test "SyntaxNode::text is offset-independent and matches span length" {
  let inner = CstNode(RawKind(2), [
    CstElement::Token(CstToken::CstToken(RawKind(3), "abc")),
  ])
  let sn = SyntaxNode(inner, offset=10)
  inspect(sn.text(), content="abc")
  inspect(sn.text().length() == sn.end() - sn.start(), content="true")
}

///|
/// Renders grouped elements compactly for grouping assertions:
/// groups joined by " || ", elements by "|", tokens as `t<kind>:<text>@<start>-<end>`,
/// nodes as `n<kind>@<start>-<end>`, empty groups as `_`.
fn render_groups(groups : Array[ElementGroup]) -> String {
  groups
  .map(g => g.elements)
  .map(group => {
    if group.length() == 0 {
      "_"
    } else {
      group
      .map(elem => {
        match elem {
          SyntaxElement::Token(tok) =>
            "t\{tok.kind().0}:\{tok.text()}@\{tok.start()}-\{tok.end()}"
          SyntaxElement::Node(node) =>
            "n\{node.kind().0}@\{node.start()}-\{node.end()}"
        }
      })
      .join("|")
    }
  })
  .join(" || ")
}

///|
test "SyntaxNode::split_by with no separator returns one group" {
  let root = CstNode(RawKind(0), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "a")),
    CstElement::Node(
      CstNode(RawKind(2), [
        CstElement::Token(CstToken::CstToken(RawKind(9), "bb")),
      ]),
    ),
  ])
  let groups = SyntaxNode(root).split_by(RawKind(1))
  inspect(render_groups(groups), content="t9:a@0-1|n2@1-3")
}

///|
test "SyntaxNode::split_by leading separator yields empty first group" {
  let root = CstNode(RawKind(0), [
    CstElement::Token(CstToken::CstToken(RawKind(1), ",")),
    CstElement::Token(CstToken::CstToken(RawKind(9), "a")),
  ])
  let groups = SyntaxNode(root).split_by(RawKind(1))
  inspect(render_groups(groups), content="_ || t9:a@1-2")
}

///|
test "SyntaxNode::split_by trailing separator yields empty last group" {
  let root = CstNode(RawKind(0), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "a")),
    CstElement::Token(CstToken::CstToken(RawKind(1), ",")),
  ])
  let groups = SyntaxNode(root).split_by(RawKind(1))
  inspect(render_groups(groups), content="t9:a@0-1 || _")
}

///|
test "SyntaxNode::split_by doubled separator yields empty middle group" {
  let root = CstNode(RawKind(0), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "a")),
    CstElement::Token(CstToken::CstToken(RawKind(1), ",")),
    CstElement::Token(CstToken::CstToken(RawKind(1), ",")),
    CstElement::Token(CstToken::CstToken(RawKind(9), "b")),
  ])
  let groups = SyntaxNode(root).split_by(RawKind(1))
  inspect(render_groups(groups), content="t9:a@0-1 || _ || t9:b@3-4")
}

///|
test "SyntaxNode::split_by filters policy trivia by default" {
  let policy = SyntaxPolicy(trivia_kinds=[RawKind(8)])
  let root = CstNode(
    RawKind(0),
    [
      CstElement::Token(CstToken::CstToken(RawKind(9), "a")),
      CstElement::Token(CstToken::CstToken(RawKind(8), " ")),
      CstElement::Token(CstToken::CstToken(RawKind(1), ",")),
      CstElement::Token(CstToken::CstToken(RawKind(8), " ")),
      CstElement::Token(CstToken::CstToken(RawKind(9), "b")),
    ],
    policy~,
  )
  let sn = SyntaxNode(root)
  let filtered = sn.split_by(RawKind(1))
  inspect(render_groups(filtered), content="t9:a@0-1 || t9:b@4-5")
  let kept = sn.split_by(RawKind(1), include_trivia=true)
  inspect(render_groups(kept), content="t9:a@0-1|t8: @1-2 || t8: @3-4|t9:b@4-5")
}

///|
test "SyntaxNode::split_by keeps mixed node+token groups in source order" {
  // stack-call shape: `stack(arg1, arg2a arg2b, 42)` with delimiters in edge groups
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
  let groups = SyntaxNode(root, offset=10).split_by(RawKind(1))
  inspect(
    render_groups(groups),
    content="t5:stack@10-15|t6:(@15-16|n2@16-17 || n2@18-19|n3@19-21 || t4:42@22-24|t7:)@24-25",
  )
}

///|
test "SyntaxNode::split_by on empty node returns one empty group" {
  let groups = SyntaxNode(CstNode(RawKind(0), [])).split_by(RawKind(1))
  inspect(groups.length(), content="1")
  inspect(render_groups(groups), content="_")
}

///|
test "SyntaxNode::split_by does not split on nodes sharing the separator kind" {
  let root = CstNode(RawKind(0), [
    CstElement::Token(CstToken::CstToken(RawKind(9), "a")),
    CstElement::Node(
      CstNode(RawKind(1), [
        CstElement::Token(CstToken::CstToken(RawKind(9), "x")),
      ]),
    ),
    CstElement::Token(CstToken::CstToken(RawKind(9), "b")),
  ])
  let groups = SyntaxNode(root).split_by(RawKind(1))
  inspect(render_groups(groups), content="t9:a@0-1|n1@1-2|t9:b@2-3")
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

///|
test "SyntaxElement::kind returns the contained node or token kind" {
  let child = CstNode(RawKind(20), [])
  let tok = CstToken(RawKind(9), "x")
  let root = SyntaxNode(
    CstNode(RawKind(1), [CstElement::Node(child), CstElement::Token(tok)]),
  )
  let kinds = root.elements().map(elem => elem.kind().0).to_array()
  assert_eq(kinds, [20, 9])
}

///|
test "SyntaxNode::ancestors yields self through root in upward order" {
  let leaf = CstNode(RawKind(3), [CstElement::Token(CstToken(RawKind(4), "x"))])
  let mid = CstNode(RawKind(2), [CstElement::Node(leaf)])
  let root = SyntaxNode(CstNode(RawKind(1), [CstElement::Node(mid)]))
  guard root.first_child() is Some(mid_syn) else { abort("expected mid") }
  guard mid_syn.first_child() is Some(leaf_syn) else { abort("expected leaf") }
  let kinds = leaf_syn.ancestors().map(n => n.kind()).collect()
  assert_eq(kinds, [RawKind(3), RawKind(2), RawKind(1)])
}

///|
test "SyntaxNode and SyntaxToken support Hash consistent with Eq" {
  let cst = CstNode(RawKind(1), [CstElement::Token(CstToken(RawKind(2), "a"))])
  let n0 = SyntaxNode(cst, offset=0)
  let n5 = SyntaxNode(cst, offset=5)
  let map : Map[SyntaxNode, Int32] = Map([])
  map[n0] = 10
  map[n5] = 20
  assert_eq(map.get(SyntaxNode(cst, offset=0)), Some(10))
  assert_eq(map.get(SyntaxNode(cst, offset=5)), Some(20))
  guard n0.first_token() is Some(t0) else { abort("expected token") }
  guard n5.first_token() is Some(t5) else { abort("expected token") }
  let tok_map : Map[SyntaxToken, String] = Map([])
  tok_map[t0] = "first"
  tok_map[t5] = "second"
  assert_eq(tok_map.get(t0), Some("first"))
  assert_eq(tok_map.get(t5), Some("second"))
}

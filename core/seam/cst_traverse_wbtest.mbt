///|
fn make_test_tree() -> CstElement raise SyntaxPolicyError {
  let foo = CstToken::CstToken(RawKind(9), "foo")
  let ws = CstToken::CstToken(RawKind(11), " ")
  let one = CstToken::CstToken(RawKind(10), "1")
  let plus = CstToken::CstToken(RawKind(12), "+")
  let two = CstToken::CstToken(RawKind(10), "2")
  let eof = CstToken::CstToken(RawKind(13), "")
  let bin_expr = CstNode(RawKind(21), [
    CstElement::Token(one),
    CstElement::Token(plus),
    CstElement::Token(two),
  ])
  let root = CstNode(RawKind(20), [
    CstElement::Token(foo),
    CstElement::Token(ws),
    CstElement::Node(bin_expr),
    CstElement::Token(eof),
  ])
  CstElement::Node(root)
}

///|
test "transform: reconstruct source text" {
  let tree = make_test_tree()
  let result = tree.transform(on_token=token => token.text().to_owned(), on_node=(
    _kind,
    children,
  ) => {
    let mut s = ""
    for child in children {
      s = s + child
    }
    s
  })
  inspect(result, content="foo 1+2")
}

///|
test "transform: count nodes" {
  let tree = make_test_tree()
  let result = tree.transform(on_token=_token => 1, on_node=(_kind, children) => {
    let mut sum = 1
    for child in children {
      sum = sum + child
    }
    sum
  })
  // 2 branch nodes + 6 leaf tokens = 8
  inspect(result, content="8")
}

///|
test "transform: single token" {
  let tok = CstToken::CstToken(RawKind(9), "x")
  let elem = CstElement::Token(tok)
  let result = elem.transform(on_token=t => t.text().to_owned(), on_node=(
    _k,
    _c,
  ) => "")
  inspect(result, content="x")
}

///|
test "iter: collects all elements" {
  let tree = make_test_tree()
  let count = tree.iter().fold(init=0, (acc, _elem) => acc + 1)
  // 2 branch nodes + 6 tokens = 8
  inspect(count, content="8")
}

///|
test "iter: find_first" {
  let tree = make_test_tree()
  let found = tree
    .iter()
    .find_first(elem => {
      match elem {
        CstElement::Token(t) => t.kind == RawKind(12) // Plus
        _ => false
      }
    })
  inspect(found is None, content="false")
  match found {
    Some(CstElement::Token(t)) => inspect(t.text().to_owned(), content="+")
    _ => inspect("unreachable", content="")
  }
}

///|
test "iter: empty node" {
  let node = CstNode(RawKind(20), [])
  let elem = CstElement::Node(node)
  let count = elem.iter().fold(init=0, (acc, _e) => acc + 1)
  inspect(count, content="1")
}

///|
test "map: identity preserves structure" {
  let tree = make_test_tree()
  let mapped = tree.rewrite(elem => elem)
  // Reconstruct source text to verify structure
  let text = mapped.transform(on_token=token => token.text().to_owned(), on_node=(
    _kind,
    children,
  ) => {
    let mut s = ""
    for child in children {
      s = s + child
    }
    s
  })
  inspect(text, content="foo 1+2")
  // Verify metadata preserved
  match mapped {
    Node(n) => {
      inspect(n.token_count, content="6")
      inspect(n.contains_error, content="false")
    }
    _ => ()
  }
}

///|
test "map: transform tokens" {
  let tree = make_test_tree()
  let mapped = tree.rewrite(elem => {
    match elem {
      CstElement::Token(t) =>
        if t.kind == RawKind(9) { // Ident
          CstElement::Token(CstToken::CstToken(t.kind, "bar"))
        } else {
          elem
        }
      _ => elem
    }
  })
  let text = mapped.transform(on_token=token => token.text().to_owned(), on_node=(
    _kind,
    children,
  ) => {
    let mut s = ""
    for child in children {
      s = s + child
    }
    s
  })
  inspect(text, content="bar 1+2")
  // Verify metadata on mapped tree
  match mapped {
    Node(n) => {
      inspect(n.token_count, content="6")
      inspect(n.contains_error, content="false")
    }
    _ => ()
  }
}

///|
test "map: single token" {
  let tok = CstToken::CstToken(RawKind(9), "x")
  let elem = CstElement::Token(tok)
  let mapped = elem.rewrite(e => {
    match e {
      CstElement::Token(t) => CstElement::Token(CstToken::CstToken(t.kind, "y"))
      _ => e
    }
  })
  match mapped {
    CstElement::Token(t) => inspect(t.text().to_owned(), content="y")
    _ => inspect("unreachable", content="")
  }
}

///|
test "map: preserves receiver token classification" {
  let tree = make_test_tree()
  let mapped = tree.rewrite(elem => elem)
  match mapped {
    Node(n) => inspect(n.token_count, content="6")
    _ => ()
  }
}

///|
test "transform: empty node" {
  let node = CstNode(RawKind(20), [])
  let result : Int32 = CstElement::Node(node).transform(on_token=_token => 1, on_node=(
    _kind,
    children,
  ) => {
    let mut sum = 1
    for child in children {
      sum = sum + child
    }
    sum
  })
  // Just the branch itself, no children
  inspect(result, content="1")
}

///|
priv suberror TraverseStop {
  StoppedAt(String)
}

///|
test "CstElement::transform supports fallible callbacks via raise?" {
  let tree = CstElement::Node(
    CstNode(RawKind(20), [
      Token(CstToken(RawKind(1), "1")),
      Token(CstToken(RawKind(2), "+")),
      Token(CstToken(RawKind(1), "2")),
    ]),
  )
  let mut caught = ""
  try {
    let _ = tree.transform(
      on_token=tok => {
        if tok.text() == "+" {
          raise StoppedAt("+")
        }
        tok.text().to_owned()
      },
      on_node=(_kind, parts) => parts.join(""),
    )
  } catch {
    StoppedAt(s) => caught = s
  }
  assert_eq(caught, "+")
}

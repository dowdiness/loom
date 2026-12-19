///|
fn make_test_tree() -> CstElement raise CstMetadataError {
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
  let result = tree.transform(token => token.text().to_owned(), (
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
  let result = tree.transform(_token => 1, (_kind, children) => {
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
  let result = elem.transform(t => t.text().to_owned(), (_k, _c) => "")
  inspect(result, content="x")
}

///|
test "fold: sum text lengths" {
  let tree = make_test_tree()
  let result = tree.fold(token => token.text_len(), (a, b) => a + b, 0)
  // "foo" + " " + "1" + "+" + "2" + "" = 7
  inspect(result, content="7")
}

///|
test "fold: count tokens only" {
  let tree = make_test_tree()
  let result = tree.fold(_token => 1, (a, b) => a + b, 0)
  // 6 leaf tokens
  inspect(result, content="6")
}

///|
test "fold: single token" {
  let tok = CstToken::CstToken(RawKind(10), "42")
  let elem = CstElement::Token(tok)
  let result = elem.fold(t => t.text_len(), (a, b) => a + b, 0)
  inspect(result, content="2")
}

///|
test "transform_fold: node count" {
  let tree = make_test_tree()
  let result = tree.transform_fold(_token => 1, _kind => 1, (_kind, acc, child) => {
    acc + child
  })
  // 2 branch nodes + 6 tokens = 8
  inspect(result, content="8")
}

///|
test "transform_fold: single token" {
  let tok = CstToken::CstToken(RawKind(10), "7")
  let elem = CstElement::Token(tok)
  let result = elem.transform_fold(t => t.text_len(), _kind => 0, (
    _kind,
    acc,
    child,
  ) => acc + child)
  inspect(result, content="1")
}

///|
test "each: visits all nodes and can terminate early" {
  let tree = make_test_tree()
  let mut count = 0
  let completed = tree.each(_elem => {
    count = count + 1
    true
  })
  inspect(completed, content="true")
  // 2 branch nodes + 6 tokens = 8
  inspect(count, content="8")
}

///|
test "each: early termination" {
  let tree = make_test_tree()
  let mut count = 0
  let completed = tree.each(elem => {
    count = count + 1
    // Stop at first Token with kind 10 (Number)
    match elem {
      CstElement::Token(t) => t.kind != RawKind(10)
      _ => true
    }
  })
  inspect(completed, content="false")
  // Root(20) -> Token(9,"foo") -> Token(11," ") -> BinaryExpr(21) -> Token(10,"1") stops
  inspect(count, content="5")
}

///|
test "each: single token" {
  let tok = CstToken::CstToken(RawKind(9), "x")
  let elem = CstElement::Token(tok)
  let mut visited = false
  let _ = elem.each(_e => {
    visited = true
    true
  })
  inspect(visited, content="true")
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
  let mapped = tree.map(elem => elem)
  // Reconstruct source text to verify structure
  let text = mapped.transform(token => token.text().to_owned(), (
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
      inspect(n.has_any_error, content="false")
    }
    _ => ()
  }
}

///|
test "map: transform tokens" {
  let tree = make_test_tree()
  let mapped = tree.map(elem => {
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
  let text = mapped.transform(token => token.text().to_owned(), (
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
      inspect(n.has_any_error, content="false")
    }
    _ => ()
  }
}

///|
test "map: single token" {
  let tok = CstToken::CstToken(RawKind(9), "x")
  let elem = CstElement::Token(tok)
  let mapped = elem.map(e => {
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
  let mapped = tree.map(elem => elem)
  match mapped {
    Node(n) => inspect(n.token_count, content="6")
    _ => ()
  }
}

///|
test "fold: empty node returns empty" {
  let node = CstNode(RawKind(20), [])
  let result = CstElement::Node(node).fold(_token => 1, (a, b) => a + b, 0)
  inspect(result, content="0")
}

///|
test "transform_fold: empty node returns init" {
  let node = CstNode(RawKind(20), [])
  let result = CstElement::Node(node).transform_fold(_token => 1, _kind => 42, (
    _kind,
    acc,
    child,
  ) => acc + child)
  inspect(result, content="42")
}

///|
test "transform: empty node" {
  let node = CstNode(RawKind(20), [])
  let result : Int32 = CstElement::Node(node).transform(_token => 1, (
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

// ── Token count with trivia filter (parameterized fold) ───────────────

///|
test "token_count: filters trivia" {
  let tree = make_test_tree()
  let ws_kind = RawKind(11)
  // 6 total tokens - 1 whitespace = 5
  inspect(tree.token_count([ws_kind]), content="5")
}

///|
test "token_count: single token non-trivia" {
  let tok = CstToken::CstToken(RawKind(9), "x")
  let elem = CstElement::Token(tok)
  inspect(elem.token_count([RawKind(11)]), content="1")
}

///|
test "token_count: single token trivia" {
  let tok = CstToken::CstToken(RawKind(11), " ")
  let elem = CstElement::Token(tok)
  inspect(elem.token_count([RawKind(11)]), content="0")
}

// ── Benchmarks ────────────────────────────────────────────────────────

///|
/// Build a large tree for benchmarking: depth levels, branching children per node.
fn generate_large_cst(
  depth : Int32,
  branching : Int32,
) -> CstElement raise CstMetadataError {
  if depth <= 0 {
    CstElement::Token(CstToken::CstToken(RawKind(9), "leaf"))
  } else {
    let children = Array(capacity=branching)
    for i = 0; i < branching; i = i + 1 {
      children.push(generate_large_cst(depth - 1, branching))
      let _ = i
    }
    CstElement::Node(CstNode(RawKind(20), children))
  }
}

///|
fn hand_written_text_len(elem : CstElement) -> Int32 {
  match elem {
    Token(t) => t.text().length()
    Node(node) =>
      for child in node.children; acc = 0 {
        continue acc + hand_written_text_len(child)
      } nobreak {
        acc
      }
  }
}

///|
fn hand_written_node_count(elem : CstElement) -> Int32 {
  match elem {
    Token(_) => 1
    Node(node) =>
      for child in node.children; acc = 1 {
        continue acc + hand_written_node_count(child)
      } nobreak {
        acc
      }
  }
}

///|
test "bench: text_len hand-written" (b : @bench.T) {
  let tree = generate_large_cst(8, 4)
  b.bench(() => {
    let _ = hand_written_text_len(tree)
  })
}

///|
test "bench: text_len via closure fold" (b : @bench.T) {
  let tree = generate_large_cst(8, 4)
  b.bench(() => {
    let _ = tree.fold(t => t.text().length(), (a, b) => a + b, 0)
  })
}

///|
test "bench: node_count hand-written" (b : @bench.T) {
  let tree = generate_large_cst(8, 4)
  b.bench(() => {
    let _ = hand_written_node_count(tree)
  })
}

///|
test "bench: node_count via closure transform_fold" (b : @bench.T) {
  let tree = generate_large_cst(8, 4)
  b.bench(() => {
    let _ = tree.transform_fold(_token => 1, _kind => 1, (_kind, acc, child) => {
      acc + child
    })
  })
}

///|
test "bench: token_count (trivia filter) via CstElement::token_count" (
  b : @bench.T,
) {
  let tree = generate_large_cst(8, 4)
  let trivia_kind = RawKind(11)
  b.bench(() => {
    let _ = tree.token_count([trivia_kind])
  })
}

///|
priv suberror TraverseStop {
  StoppedAt(String)
}

///|
test "CstElement traversals support fallible callbacks via raise?" {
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
      tok => {
        if tok.text() == "+" {
          raise StoppedAt("+")
        }
        tok.text().to_owned()
      },
      (_kind, parts) => parts.join(""),
    )
  } catch {
    StoppedAt(s) => caught = s
  }
  assert_eq(caught, "+")

  let mut fold_caught = ""
  try {
    let _ = tree.fold(
      tok => {
        if tok.text() == "2" {
          raise StoppedAt("2")
        }
        1
      },
      (a, b) => a + b,
      0,
    )
  } catch {
    StoppedAt(s) => fold_caught = s
  }
  assert_eq(fold_caught, "2")

  let mut each_caught = ""
  try {
    let _ = tree.each(elem => {
      match elem {
        Token(tok) if tok.text() == "1" => raise StoppedAt("1")
        _ => true
      }
    })
  } catch {
    StoppedAt(s) => each_caught = s
  }
  assert_eq(each_caught, "1")
}

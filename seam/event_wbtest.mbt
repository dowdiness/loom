///|
let event_test_policy : CstMetadataPolicy = CstMetadataPolicy::unclassified()

///|
fn build_test_tree(
  events : Array[ParseEvent],
  root_kind : RawKind,
) -> CstNode raise {
  build_tree(events, root_kind, policy=event_test_policy)
}

///|
fn build_test_tree_interned(
  events : Array[ParseEvent],
  root_kind : RawKind,
  interner : Interner,
) -> CstNode raise {
  build_tree(
    events,
    root_kind,
    policy=event_test_policy,
    interning=Tokens(interner),
  )
}

///|
test "build_tree: single token produces root node" {
  let events = [ParseEvent::Token(RawKind(10), "42")]
  let root = build_test_tree(events, RawKind(22))
  inspect(root.kind == RawKind(22), content="true")
  inspect(root.children.length(), content="1")
  inspect(root.text_len, content="2")
}

///|
test "build_tree: token keeps source span" {
  let source = "let x"
  let events = [
    ParseEvent::Token(RawKind(9), source.legacy_view(start=4, end=5)),
  ]
  let root = build_test_tree(events, RawKind(22))
  match root.children[0] {
    CstElement::Token(tok) => {
      inspect(
        physical_equal(tok.unsafe_backing_source(), source),
        content="true",
      )
      inspect(tok.start_offset(), content="4")
      inspect(tok.end_offset(), content="5")
      inspect(tok.text(), content="x")
      inspect(tok.is_source_backed(), content="true")
    }
    _ => abort("expected token")
  }
}

///|
test "TreeBuilder: synthetic zero-width token records non-source provenance" {
  let builder = TreeBuilder(RawKind(22), policy=event_test_policy)
  builder.synthetic_zero_width_token(RawKind(9))
  let root = builder.finish()
  match root.children[0] {
    CstElement::Token(tok) => {
      inspect(tok.text(), content="")
      inspect(tok.is_source_backed(), content="false")
    }
    _ => abort("expected token")
  }
}

///|
test "build_tree: distinct node kinds token kinds and text stay distinct" {
  let expected = [
    (RawKind(1), RawKind(9), "x"),
    (RawKind(2), RawKind(9), "x"),
    (RawKind(2), RawKind(10), "x"),
    (RawKind(2), RawKind(10), "y"),
  ]
  let events : Array[ParseEvent] = []
  for (node_kind, token_kind, text) in expected {
    events.push(StartNode(node_kind))
    events.push(Token(token_kind, text[:]))
    events.push(FinishNode)
  }
  let syntax = SyntaxNode::from_cst(build_test_tree(events, RawKind(0)))
  let actual = syntax
    .children()
    .map(node => {
      let token = node.tokens().head().unwrap()
      (node.kind(), token.kind(), token.text().to_owned())
    })
    .to_array()
  assert_eq(actual, expected)
}

///|
test "build_tree: identical leaves have distinct structural positions" {
  let source = "xx"
  let events : Array[ParseEvent] = []
  for i in 0..<2 {
    events.push(StartNode(RawKind(1)))
    events.push(Token(RawKind(9), source.legacy_view(start=i, end=i + 1)))
    events.push(FinishNode)
  }
  let syntax = SyntaxNode::from_cst(build_test_tree(events, RawKind(0)))
  let spans = syntax
    .deep_tokens()
    .map(token => (token.start(), token.end()))
    .to_array()
  assert_eq(spans, [(0, 1), (1, 2)])
}

///|
test "TreeBuilder: equal empty text does not erase token provenance" {
  let source_backed = [true, true, false, false, true]
  let builder = TreeBuilder(RawKind(0), policy=event_test_policy)
  for is_source_backed in source_backed {
    builder.start_node(RawKind(1))
    if is_source_backed {
      builder.token(RawKind(9), "")
    } else {
      builder.synthetic_zero_width_token(RawKind(9))
    }
    builder.finish_node()
  }
  let root = builder.finish()
  let actual = CstElement::Node(root)
    .iter()
    .filter_map(element => {
      match element {
        Token(token) => Some(token.is_source_backed())
        Node(_) => None
      }
    })
    .to_array()
  assert_eq(actual, source_backed)
}

///|
test "TreeBuilder (Full): token provenance prevents node collapse" {
  let interner = Interner::new()
  let node_interner = NodeInterner::new()
  let source_builder = TreeBuilder(
    RawKind(0),
    policy=event_test_policy,
    interning=Full(interner, node_interner),
  )
  source_builder.start_node(RawKind(1))
  source_builder.token(RawKind(9), "")
  source_builder.finish_node()
  let synthetic_builder = TreeBuilder(
    RawKind(0),
    policy=event_test_policy,
    interning=Full(interner, node_interner),
  )
  synthetic_builder.start_node(RawKind(1))
  synthetic_builder.synthetic_zero_width_token(RawKind(9))
  synthetic_builder.finish_node()
  let source_tree = source_builder.finish()
  let synthetic_tree = synthetic_builder.finish()
  match (source_tree.children[0], synthetic_tree.children[0]) {
    (CstElement::Node(source_node), CstElement::Node(synthetic_node)) => {
      inspect(physical_equal(source_node, synthetic_node), content="false")
      inspect(source_node == synthetic_node, content="false")
      match (source_node.children[0], synthetic_node.children[0]) {
        (CstElement::Token(source_tok), CstElement::Token(synthetic_tok)) => {
          inspect(source_tok.is_source_backed(), content="true")
          inspect(synthetic_tok.is_source_backed(), content="false")
        }
        _ => abort("expected token children")
      }
    }
    _ => abort("expected node children")
  }
}

///|
test "build_tree: public ReuseNode copies token backing source" {
  let old_source = "secret keep"
  let token = CstToken::CstToken(
    RawKind(9),
    old_source.legacy_view(start=7, end=11),
  )
  let reused = CstNode::new_unclassified(RawKind(1), [CstElement::Token(token)])
  let root = build_test_tree([ParseEvent::ReuseNode(reused)], RawKind(0))
  match root.children[0] {
    CstElement::Node(node) =>
      match node.children[0] {
        CstElement::Token(tok) => {
          inspect(tok.text(), content="keep")
          inspect(tok.unsafe_backing_source(), content="keep")
          inspect(tok.start_offset(), content="0")
          inspect(tok.end_offset(), content="4")
        }
        _ => abort("expected token")
      }
    _ => abort("expected node")
  }
}

///|
test "build_tree: public ReuseNode accepts equivalent metadata policy" {
  let ws = RawKind(0)
  let id = RawKind(1)
  let reused_policy = CstMetadataPolicy::new([ws])
  let build_policy = CstMetadataPolicy::new([ws, ws])
  let reused = CstNode::new(
    RawKind(2),
    [
      CstElement::Token(CstToken::CstToken(ws, " ")),
      CstElement::Token(CstToken::CstToken(id, "x")),
    ],
    policy=reused_policy,
  )
  inspect(reused.token_count, content="1")
  let root = build_tree(
    [ParseEvent::ReuseNode(reused)],
    RawKind(3),
    policy=build_policy,
  )
  match root.children[0] {
    CstElement::Node(node) => inspect(node.token_count, content="1")
    _ => abort("expected node")
  }
  inspect(root.token_count, content="1")
}

///|
test "build_tree: nested StartNode/FinishNode" {
  let events = [
    ParseEvent::StartNode(RawKind(19)), // IntLiteral
    ParseEvent::Token(RawKind(10), "5"),
    ParseEvent::FinishNode,
  ]
  let root = build_test_tree(events, RawKind(22))
  inspect(root.kind == RawKind(22), content="true")
  inspect(root.children.length(), content="1")
  let child = match root.children[0] {
    CstElement::Node(n) => n
    CstElement::Token(_) => abort("expected node")
  }
  inspect(child.kind == RawKind(19), content="true")
  inspect(child.text_len, content="1")
}

///|
test "build_tree: missing FinishNode raises" {
  try
    build_test_tree(
      [ParseEvent::StartNode(RawKind(19)), ParseEvent::Token(RawKind(10), "5")],
      RawKind(22),
    )
  catch {
    _ => ()
  } noraise {
    _ => abort("expected missing FinishNode to raise")
  }
}

///|
test "build_tree: leading FinishNode raises" {
  try build_test_tree([ParseEvent::FinishNode], RawKind(22)) catch {
    _ => ()
  } noraise {
    _ => abort("expected leading FinishNode to raise")
  }
}

///|
test "build_tree: extra FinishNode raises" {
  try
    build_test_tree(
      [
        ParseEvent::StartNode(RawKind(19)),
        ParseEvent::Token(RawKind(10), "5"),
        ParseEvent::FinishNode,
        ParseEvent::FinishNode,
      ],
      RawKind(22),
    )
  catch {
    _ => ()
  } noraise {
    _ => abort("expected extra FinishNode to raise")
  }
}

///|
test "build_tree_interned: structurally equal to build_tree" {
  let root_kind = RawKind(0)
  let node_kind = RawKind(1)
  let tok_kind = RawKind(2)
  let events1 = [
    ParseEvent::StartNode(node_kind),
    ParseEvent::Token(tok_kind, "x"),
    ParseEvent::Token(tok_kind, "x"),
    ParseEvent::FinishNode,
  ]
  let events2 = [
    ParseEvent::StartNode(node_kind),
    ParseEvent::Token(tok_kind, "x"),
    ParseEvent::Token(tok_kind, "x"),
    ParseEvent::FinishNode,
  ]
  let plain = build_test_tree(events1, root_kind)
  let interner = Interner::new()
  let interned = build_test_tree_interned(events2, root_kind, interner)
  inspect(plain == interned, content="true")
}

///|
test "build_tree_fully_interned: identical subtrees share canonical reference" {
  let interner = Interner::new()
  let ni = NodeInterner::new()
  let events : Array[ParseEvent] = [Token(RawKind(1), "x")]
  let ws = RawKind(99)
  let policy = CstMetadataPolicy::new([ws])
  let root_kind = RawKind(0)
  let t1 = build_tree(events, root_kind, policy~, interning=Full(interner, ni))
  let t2 = build_tree(events, root_kind, policy~, interning=Full(interner, ni))
  inspect(t1 == t2, content="true")
  inspect(ni.size() <= 2, content="true") // root + child, no duplication
}

///|
test "build_tree_interned: interner size bounded by vocabulary" {
  let root_kind = RawKind(0)
  let tok_kind = RawKind(1)
  let interner = Interner::new()
  let events : Array[ParseEvent] = []
  for _ in 0..<100 {
    events.push(ParseEvent::Token(tok_kind, "x"))
  }
  let _ = build_test_tree_interned(events, root_kind, interner)
  inspect(interner.size(), content="1")
}

///|
test "build_tree keeps >8 same-kind siblings flat with offset index" {
  let events : Array[ParseEvent] = []
  events.push(StartNode(RawKind(1)))
  for _i = 0; _i < 16; _i = _i + 1 {
    events.push(StartNode(RawKind(2)))
    events.push(Token(RawKind(100), "x"))
    events.push(FinishNode)
  }
  events.push(FinishNode)
  let tree = build_test_tree(events, RawKind(0))
  let parent = match tree.children[0] {
    CstElement::Node(n) => n
    CstElement::Token(_) => abort("expected node")
  }
  inspect(parent.children.length(), content="16")
  assert_true(parent.child_ends is Some(_))
  let syn = SyntaxNode::from_cst(tree)
  let parent_syn = syn.first_child().unwrap()
  inspect(parent_syn.children().count(), content="16")
}

///|
test "build_tree preserves offsets for >8 siblings" {
  let events : Array[ParseEvent] = []
  events.push(StartNode(RawKind(1)))
  for _i = 0; _i < 12; _i = _i + 1 {
    events.push(StartNode(RawKind(2)))
    events.push(Token(RawKind(100), "ab"))
    events.push(FinishNode)
  }
  events.push(FinishNode)
  let tree = build_test_tree(events, RawKind(0))
  let syn = SyntaxNode::from_cst(tree)
  let parent_syn = syn.first_child().unwrap()
  let children = parent_syn.children().to_array()
  inspect(children.length(), content="12")
  for i = 0; i < children.length(); i = i + 1 {
    inspect(children[i].start() == i * 2, content="true")
  }
}

///|
test "build_tree handles single child without grouping" {
  let events : Array[ParseEvent] = []
  events.push(StartNode(RawKind(1)))
  events.push(StartNode(RawKind(2)))
  events.push(Token(RawKind(100), "x"))
  events.push(FinishNode)
  events.push(FinishNode)
  let tree = build_test_tree(events, RawKind(0))
  let parent = match tree.children[0] {
    CstElement::Node(n) => n
    CstElement::Token(_) => abort("expected node")
  }
  inspect(parent.children.length(), content="1")
}

///|
test "build_tree handles empty children" {
  let events : Array[ParseEvent] = []
  events.push(StartNode(RawKind(1)))
  events.push(FinishNode)
  let tree = build_test_tree(events, RawKind(0))
  let parent = match tree.children[0] {
    CstElement::Node(n) => n
    CstElement::Token(_) => abort("expected node")
  }
  inspect(parent.children.length(), content="0")
}

///|
test "build_tree: ReuseNode shares detached node in O(1) for plain and token-interned materializers" {
  let interner = Interner::new()
  let initial = build_test_tree_interned(
    [
      ParseEvent::StartNode(RawKind(1)),
      ParseEvent::Token(RawKind(9), "keep"),
      ParseEvent::FinishNode,
    ],
    RawKind(0),
    interner,
  )
  let detached_child = match initial.children[0] {
    CstElement::Node(n) => n
    CstElement::Token(_) => abort("expected node")
  }
  inspect(detached_child.detached, content="true")

  // PlainMaterializer shares detached node directly when policy matches.
  let plain_reused = build_test_tree(
    [ParseEvent::ReuseNode(detached_child)],
    RawKind(0),
  )
  match plain_reused.children[0] {
    CstElement::Node(n) =>
      inspect(physical_equal(n, detached_child), content="true")
    CstElement::Token(_) => abort("expected node")
  }

  // TokenInternedMaterializer shares detached node directly when policy matches.
  let interned_reused = build_test_tree_interned(
    [ParseEvent::ReuseNode(detached_child)],
    RawKind(0),
    interner,
  )
  match interned_reused.children[0] {
    CstElement::Node(n) =>
      inspect(physical_equal(n, detached_child), content="true")
    CstElement::Token(_) => abort("expected node")
  }
}

///|
test "build_tree: ReuseNode detaches source-sliced node from old buffer" {
  let old_source = "prefix keep suffix"
  let sliced_tok = CstToken::CstToken(
    RawKind(9),
    old_source.legacy_view(start=7, end=11),
  )
  let non_detached = CstNode::new(
    RawKind(1),
    [CstElement::Token(sliced_tok)],
    policy=event_test_policy,
  )
  inspect(non_detached.detached, content="false")

  let interner = Interner::new()
  let rebuilt = build_test_tree_interned(
    [ParseEvent::ReuseNode(non_detached)],
    RawKind(0),
    interner,
  )
  match rebuilt.children[0] {
    CstElement::Node(n) => {
      inspect(physical_equal(n, non_detached), content="false")
      inspect(n.detached, content="true")
      match n.children[0] {
        CstElement::Token(tok) => {
          inspect(tok.text(), content="keep")
          inspect(
            physical_equal(tok.unsafe_backing_source(), old_source),
            content="false",
          )
        }
        _ => abort("expected token")
      }
    }
    CstElement::Token(_) => abort("expected node")
  }
}

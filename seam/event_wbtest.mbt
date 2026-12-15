///|
let event_test_policy : CstMetadataPolicy = CstMetadataPolicy::unclassified()

///|
fn build_test_tree(
  root_kind : RawKind,
  emit : (TreeBuilder) -> Unit raise EventStreamError,
) -> CstNode raise {
  let builder = TreeBuilder(root_kind, policy=event_test_policy)
  emit(builder)
  builder.finish()
}

///|
fn build_test_tree_interned(
  root_kind : RawKind,
  interner : Interner,
  emit : (TreeBuilder) -> Unit raise EventStreamError,
) -> CstNode raise {
  let builder = TreeBuilder(
    root_kind,
    policy=event_test_policy,
    interning=Tokens(interner),
  )
  emit(builder)
  builder.finish()
}

///|
test "TreeBuilder: single token produces root node" {
  let root = build_test_tree(RawKind(22), builder => {
    builder.token(RawKind(10), "42")
  })
  inspect(root.kind == RawKind(22), content="true")
  inspect(root.children.length(), content="1")
  inspect(root.text_len, content="2")
}

///|
test "TreeBuilder: token keeps source span" {
  let source = "let x"
  let root = build_test_tree(RawKind(22), builder => {
    builder.token(RawKind(9), source.legacy_view(start=4, end=5))
  })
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
  let root = build_test_tree(RawKind(22), builder => {
    builder.synthetic_zero_width_token(RawKind(9))
  })
  match root.children[0] {
    CstElement::Token(tok) => {
      inspect(tok.text(), content="")
      inspect(tok.is_source_backed(), content="false")
    }
    _ => abort("expected token")
  }
}

///|
test "TreeBuilder: distinct node kinds token kinds and text stay distinct" {
  let expected = [
    (RawKind(1), RawKind(9), "x"),
    (RawKind(2), RawKind(9), "x"),
    (RawKind(2), RawKind(10), "x"),
    (RawKind(2), RawKind(10), "y"),
  ]
  let cst = build_test_tree(RawKind(0), builder => {
    for (node_kind, token_kind, text) in expected {
      builder.start_node(node_kind)
      builder.token(token_kind, text[:])
      builder.finish_node()
    }
  })
  let syntax = SyntaxNode::from_cst(cst)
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
test "TreeBuilder: identical leaves have distinct structural positions" {
  let source = "xx"
  let cst = build_test_tree(RawKind(0), builder => {
    for i in 0..<2 {
      builder.start_node(RawKind(1))
      builder.token(RawKind(9), source.legacy_view(start=i, end=i + 1))
      builder.finish_node()
    }
  })
  let syntax = SyntaxNode::from_cst(cst)
  let spans = syntax
    .deep_tokens()
    .map(token => (token.start(), token.end()))
    .to_array()
  assert_eq(spans, [(0, 1), (1, 2)])
}

///|
test "TreeBuilder: equal empty text does not erase token provenance" {
  let source_backed = [true, true, false, false, true]
  let root = build_test_tree(RawKind(0), builder => {
    for is_source_backed in source_backed {
      builder.start_node(RawKind(1))
      if is_source_backed {
        builder.token(RawKind(9), "")
      } else {
        builder.synthetic_zero_width_token(RawKind(9))
      }
      builder.finish_node()
    }
  })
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
test "TreeBuilder: reuse_node copies token backing source" {
  let old_source = "secret keep"
  let token = CstToken::CstToken(
    RawKind(9),
    old_source.legacy_view(start=7, end=11),
  )
  let reused = CstNode::new_unclassified(RawKind(1), [CstElement::Token(token)])
  let root = build_test_tree(RawKind(0), builder => builder.reuse_node(reused))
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
test "TreeBuilder: reuse_node accepts equivalent metadata policy" {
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
  let builder = TreeBuilder(RawKind(3), policy=build_policy)
  builder.reuse_node(reused)
  let root = builder.finish()
  match root.children[0] {
    CstElement::Node(node) => inspect(node.token_count, content="1")
    _ => abort("expected node")
  }
  inspect(root.token_count, content="1")
}

///|
test "TreeBuilder: nested start_node/finish_node" {
  let root = build_test_tree(RawKind(22), builder => {
    builder.start_node(RawKind(19)) // IntLiteral
    builder.token(RawKind(10), "5")
    builder.finish_node()
  })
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
test "TreeBuilder: missing finish_node raises" {
  try
    build_test_tree(RawKind(22), builder => {
      builder.start_node(RawKind(19))
      builder.token(RawKind(10), "5")
    })
  catch {
    _ => ()
  } noraise {
    _ => abort("expected missing finish_node to raise")
  }
}

///|
test "TreeBuilder: leading finish_node raises" {
  try build_test_tree(RawKind(22), builder => builder.finish_node()) catch {
    _ => ()
  } noraise {
    _ => abort("expected leading finish_node to raise")
  }
}

///|
test "TreeBuilder: extra finish_node raises" {
  try
    build_test_tree(RawKind(22), builder => {
      builder.start_node(RawKind(19))
      builder.token(RawKind(10), "5")
      builder.finish_node()
      builder.finish_node()
    })
  catch {
    _ => ()
  } noraise {
    _ => abort("expected extra finish_node to raise")
  }
}

///|
test "TreeBuilder (Tokens): structurally equal to Disabled" {
  let root_kind = RawKind(0)
  let node_kind = RawKind(1)
  let tok_kind = RawKind(2)
  let plain = build_test_tree(root_kind, builder => {
    builder.start_node(node_kind)
    builder.token(tok_kind, "x")
    builder.token(tok_kind, "x")
    builder.finish_node()
  })
  let interner = Interner::new()
  let interned = build_test_tree_interned(root_kind, interner, builder => {
    builder.start_node(node_kind)
    builder.token(tok_kind, "x")
    builder.token(tok_kind, "x")
    builder.finish_node()
  })
  inspect(plain == interned, content="true")
}

///|
test "TreeBuilder (Full): identical subtrees share canonical reference" {
  let interner = Interner::new()
  let ni = NodeInterner::new()
  let ws = RawKind(99)
  let policy = CstMetadataPolicy::new([ws])
  let root_kind = RawKind(0)
  let b1 = TreeBuilder(root_kind, policy~, interning=Full(interner, ni))
  b1.token(RawKind(1), "x")
  let t1 = b1.finish()
  let b2 = TreeBuilder(root_kind, policy~, interning=Full(interner, ni))
  b2.token(RawKind(1), "x")
  let t2 = b2.finish()
  inspect(t1 == t2, content="true")
  inspect(ni.size() <= 2, content="true") // root + child, no duplication
}

///|
test "TreeBuilder (Tokens): interner size bounded by vocabulary" {
  let root_kind = RawKind(0)
  let tok_kind = RawKind(1)
  let interner = Interner::new()
  let _ = build_test_tree_interned(root_kind, interner, builder => {
    for _ in 0..<100 {
      builder.token(tok_kind, "x")
    }
  })
  inspect(interner.size(), content="1")
}

///|
test "TreeBuilder keeps >8 same-kind siblings flat with offset index" {
  let tree = build_test_tree(RawKind(0), builder => {
    builder.start_node(RawKind(1))
    for _i = 0; _i < 16; _i = _i + 1 {
      builder.start_node(RawKind(2))
      builder.token(RawKind(100), "x")
      builder.finish_node()
    }
    builder.finish_node()
  })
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
test "TreeBuilder preserves offsets for >8 siblings" {
  let tree = build_test_tree(RawKind(0), builder => {
    builder.start_node(RawKind(1))
    for _i = 0; _i < 12; _i = _i + 1 {
      builder.start_node(RawKind(2))
      builder.token(RawKind(100), "ab")
      builder.finish_node()
    }
    builder.finish_node()
  })
  let syn = SyntaxNode::from_cst(tree)
  let parent_syn = syn.first_child().unwrap()
  let children = parent_syn.children().to_array()
  inspect(children.length(), content="12")
  for i = 0; i < children.length(); i = i + 1 {
    inspect(children[i].start() == i * 2, content="true")
  }
}

///|
test "TreeBuilder handles single child without grouping" {
  let tree = build_test_tree(RawKind(0), builder => {
    builder.start_node(RawKind(1))
    builder.start_node(RawKind(2))
    builder.token(RawKind(100), "x")
    builder.finish_node()
    builder.finish_node()
  })
  let parent = match tree.children[0] {
    CstElement::Node(n) => n
    CstElement::Token(_) => abort("expected node")
  }
  inspect(parent.children.length(), content="1")
}

///|
test "TreeBuilder handles empty children" {
  let tree = build_test_tree(RawKind(0), builder => {
    builder.start_node(RawKind(1))
    builder.finish_node()
  })
  let parent = match tree.children[0] {
    CstElement::Node(n) => n
    CstElement::Token(_) => abort("expected node")
  }
  inspect(parent.children.length(), content="0")
}

///|
test "TreeBuilder: reuse_node shares detached node in O(1) for Disabled and Tokens" {
  let interner = Interner::new()
  let initial = build_test_tree_interned(RawKind(0), interner, builder => {
    builder.start_node(RawKind(1))
    builder.token(RawKind(9), "keep")
    builder.finish_node()
  })
  let detached_child = match initial.children[0] {
    CstElement::Node(n) => n
    CstElement::Token(_) => abort("expected node")
  }
  inspect(detached_child.detached, content="true")

  let plain_reused = build_test_tree(RawKind(0), builder => {
    builder.reuse_node(detached_child)
  })
  match plain_reused.children[0] {
    CstElement::Node(n) =>
      inspect(physical_equal(n, detached_child), content="true")
    CstElement::Token(_) => abort("expected node")
  }

  let interned_reused = build_test_tree_interned(RawKind(0), interner, builder => {
    builder.reuse_node(detached_child)
  })
  match interned_reused.children[0] {
    CstElement::Node(n) =>
      inspect(physical_equal(n, detached_child), content="true")
    CstElement::Token(_) => abort("expected node")
  }
}

///|
test "TreeBuilder: reuse_node detaches source-sliced node from old buffer" {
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
  let rebuilt = build_test_tree_interned(RawKind(0), interner, builder => {
    builder.reuse_node(non_detached)
  })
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

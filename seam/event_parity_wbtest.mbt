// event_parity_wbtest.mbt — Shared parity test corpus proving behavioral
// equivalence across Interning::Disabled, Interning::Tokens, and
// Interning::Full (Issue #787).

///|
fn assert_cst_node_parity(a : CstNode, b : CstNode) -> Unit raise {
  assert_eq(a == b, true)
  assert_eq(a.kind, b.kind)
  assert_eq(a.text_len, b.text_len)
  assert_eq(a.token_count, b.token_count)
  assert_eq(a.has_any_error, b.has_any_error)
  assert_eq(a.child_ends, b.child_ends)
  assert_eq(a.children.length(), b.children.length())
  for i in 0..<a.children.length() {
    match (a.children[i], b.children[i]) {
      (CstElement::Token(ta), CstElement::Token(tb)) => {
        assert_eq(ta.kind, tb.kind)
        assert_eq(ta.text(), tb.text())
        assert_eq(ta.is_source_backed(), tb.is_source_backed())
      }
      (CstElement::Node(na), CstElement::Node(nb)) =>
        assert_cst_node_parity(na, nb)
      _ => abort("CST element kind mismatch between builders")
    }
  }
}

///|
fn assert_tree_builder_parity(
  root_kind : RawKind,
  policy : CstMetadataPolicy,
  emit : (TreeBuilder) -> Unit raise EventStreamError,
) -> (CstNode, CstNode, CstNode, Interner, Interner, NodeInterner) raise {
  let plain_builder = TreeBuilder(root_kind, policy~)
  emit(plain_builder)
  let plain = plain_builder.finish()

  let token_interner = Interner::new()
  let interned_builder = TreeBuilder(
    root_kind,
    policy~,
    interning=Tokens(token_interner),
  )
  emit(interned_builder)
  let interned = interned_builder.finish()

  let full_token_interner = Interner::new()
  let full_node_interner = NodeInterner::new()
  let full_builder = TreeBuilder(
    root_kind,
    policy~,
    interning=Full(full_token_interner, full_node_interner),
  )
  emit(full_builder)
  let fully_interned = full_builder.finish()

  assert_cst_node_parity(plain, interned)
  assert_cst_node_parity(plain, fully_interned)
  (
    plain, interned, fully_interned, token_interner, full_token_interner, full_node_interner,
  )
}

///|
fn assert_events_same_error(
  events : Array[ParseEvent],
  root_kind : RawKind,
  policy : CstMetadataPolicy,
  expected : EventStreamError,
) -> Unit raise {
  let strategies : Array[Interning] = [
    Disabled,
    Tokens(Interner::new()),
    Full(Interner::new(), NodeInterner::new()),
  ]
  for interning in strategies {
    let actual : EventStreamError? = try {
      let _ = build_tree(events, root_kind, policy~, interning~)
      None
    } catch {
      err => Some(err)
    }
    assert_eq(actual, Some(expected))
  }
}

///|
test "parity: all TreeBuilder operations and trivia/error/incomplete metadata" {
  let ws = RawKind(1)
  let ident = RawKind(2)
  let err_kind = RawKind(99)
  let incomplete_kind = RawKind(98)
  let policy = CstMetadataPolicy::new(
    [ws],
    error_kind=Some(err_kind),
    incomplete_kind=Some(incomplete_kind),
  )

  let old_source = "secret keep ok"
  let reused_matching = CstNode::new(
    RawKind(10),
    [
      CstElement::Token(
        CstToken::CstToken(ws, old_source.legacy_view(start=6, end=7)),
      ),
      CstElement::Token(
        CstToken::CstToken(ident, old_source.legacy_view(start=7, end=11)),
      ),
      CstElement::Token(CstToken::synthetic_zero_width(ident)),
    ],
    policy~,
  )
  let current_source = "x keep  keep!"

  let (plain, interned, fully_interned, _, _, node_interner) = assert_tree_builder_parity(
    RawKind(0),
    policy,
    builder => {
      builder.start_node(RawKind(20))
      builder.token(ident, current_source.legacy_view(start=0, end=1))
      builder.token(ident, "")
      builder.synthetic_zero_width_token(ident)
      builder.finish_node()

      // ReuseNode (detaches source-sliced subtree from old_source)
      builder.reuse_node(reused_matching)

      // Error and incomplete nodes to verify metadata propagation
      builder.start_node(err_kind)
      builder.token(ws, " ")
      builder.finish_node()
      builder.start_node(incomplete_kind)
      builder.token(ident, "y")
      builder.finish_node()

      // Repeated single-token leaves (exercises full interning)
      for _ in 0..<10 {
        builder.start_node(RawKind(30))
        builder.token(ident, "dup")
        builder.finish_node()
      }
    },
  )
  assert_eq(plain.has_any_error, true)
  assert_true(plain.child_ends is Some(_))
  assert_true(interned.child_ends is Some(_))
  assert_true(fully_interned.child_ends is Some(_))
  assert_true(node_interner.size() > 0)

  // 1. All builders detach source-sliced ReuseNode from old_source
  for tree in [plain, interned, fully_interned] {
    match tree.children[1] {
      CstElement::Node(n) =>
        match n.children[1] {
          CstElement::Token(tok) => {
            assert_eq(
              physical_equal(tok.unsafe_backing_source(), old_source),
              false,
            )
            assert_eq(tok.text(), "keep")
          }
          _ => abort("expected token")
        }
      _ => abort("expected node")
    }
  }
  // 2. Fully-interned shares canonical references for repeated identical nodes
  match (fully_interned.children[4], fully_interned.children[5]) {
    (CstElement::Node(a), CstElement::Node(b)) =>
      assert_eq(physical_equal(a, b), true)
    _ => abort("expected repeated nodes")
  }
}

///|
test "parity: equivalent metadata policies accepted across all builders" {
  let ws = RawKind(1)
  let id = RawKind(2)
  let reused_policy = CstMetadataPolicy::new([ws])
  let build_policy = CstMetadataPolicy::new([ws, ws])
  let reused = CstNode::new(
    RawKind(10),
    [
      CstElement::Token(CstToken::CstToken(ws, " ")),
      CstElement::Token(CstToken::CstToken(id, "x")),
    ],
    policy=reused_policy,
  )
  let (plain, _, _, _, _, _) = assert_tree_builder_parity(
    RawKind(0),
    build_policy,
    builder => builder.reuse_node(reused),
  )
  assert_eq(plain.token_count, 1)
}

///|
test "parity: malformed event streams raise identical EventStreamError" {
  let policy = event_test_policy
  let root = RawKind(0)

  let events_leading : Array[ParseEvent] = [ParseEvent::FinishNode]
  assert_events_same_error(
    events_leading,
    root,
    policy,
    EventStreamError::UnbalancedFinish,
  )

  let events_extra : Array[ParseEvent] = [
    ParseEvent::StartNode(RawKind(1)),
    ParseEvent::Token(RawKind(2), "a"),
    ParseEvent::FinishNode,
    ParseEvent::FinishNode,
  ]
  assert_events_same_error(
    events_extra,
    root,
    policy,
    EventStreamError::UnbalancedFinish,
  )

  let events_unclosed1 : Array[ParseEvent] = [
    ParseEvent::StartNode(RawKind(1)),
    ParseEvent::Token(RawKind(2), "a"),
  ]
  assert_events_same_error(
    events_unclosed1,
    root,
    policy,
    EventStreamError::UnbalancedStart(missing_finishes=1),
  )

  let events_unclosed3 : Array[ParseEvent] = [
    ParseEvent::StartNode(RawKind(1)),
    ParseEvent::StartNode(RawKind(2)),
    ParseEvent::StartNode(RawKind(3)),
    ParseEvent::Token(RawKind(4), "a"),
  ]
  assert_events_same_error(
    events_unclosed3,
    root,
    policy,
    EventStreamError::UnbalancedStart(missing_finishes=3),
  )

  // Structural errors must also fail preflight without mutating interners.
  for events in [events_extra, events_unclosed1, events_unclosed3] {
    let interner = Interner::new()
    try {
      let _ = build_tree(events, root, policy~, interning=Tokens(interner))
    } catch {
      _ => ()
    }
    assert_eq(interner.size(), 0)

    let interner2 = Interner::new()
    let node_interner = NodeInterner::new()
    try {
      let _ = build_tree(
        events,
        root,
        policy~,
        interning=Full(interner2, node_interner),
      )
    } catch {
      _ => ()
    }
    assert_eq(interner2.size(), 0)
    assert_eq(node_interner.size(), 0)
  }
}

///|
test "parity: reuse policy mismatch fails preflight before interning" {
  let policy_a = CstMetadataPolicy::new([RawKind(1)])
  let policy_b = CstMetadataPolicy::new([RawKind(2)])
  let mismatched = CstNode::new(
    RawKind(10),
    [CstElement::Token(CstToken::CstToken(RawKind(3), "x"))],
    policy=policy_a,
  )

  let events : Array[ParseEvent] = [
    ParseEvent::Token(RawKind(3), "before"),
    ParseEvent::ReuseNode(mismatched),
  ]

  assert_events_same_error(
    events,
    RawKind(0),
    policy_b,
    EventStreamError::ReusePolicyMismatch,
  )
  let interner = Interner::new()
  try {
    let _ = build_tree(
      events,
      RawKind(0),
      policy=policy_b,
      interning=Tokens(interner),
    )
  } catch {
    _ => ()
  }
  assert_eq(interner.size(), 0)

  let interner2 = Interner::new()
  let node_interner = NodeInterner::new()
  try {
    let _ = build_tree(
      events,
      RawKind(0),
      policy=policy_b,
      interning=Full(interner2, node_interner),
    )
  } catch {
    _ => ()
  }
  assert_eq(interner2.size(), 0)
  assert_eq(node_interner.size(), 0)
}

///|
test "parity: public build_tree accepts ArrayView across all Interning strategies" {
  let ws = RawKind(1)
  let tok = RawKind(2)
  let policy = CstMetadataPolicy::new([ws])
  let reused = CstNode::new(
    RawKind(10),
    [
      CstElement::Token(CstToken::CstToken(ws, " ")),
      CstElement::Token(CstToken::CstToken(tok, "z")),
    ],
    policy~,
  )
  let events : Array[ParseEvent] = [
    ParseEvent::Token(ws, " "),
    ParseEvent::StartNode(RawKind(20)),
    ParseEvent::Token(tok, "a"),
    ParseEvent::ReuseNode(reused),
    ParseEvent::FinishNode,
    ParseEvent::Token(tok, ""),
  ]
  let sub : Array[ParseEvent] = [
    ParseEvent::StartNode(RawKind(20)),
    ParseEvent::Token(tok, "a"),
    ParseEvent::ReuseNode(reused),
    ParseEvent::FinishNode,
    ParseEvent::Token(tok, ""),
  ]
  let plain = build_tree(sub, RawKind(0), policy~)
  let sliced = build_tree(events[1:], RawKind(0), policy~)
  let interned = build_tree(
    events[1:],
    RawKind(0),
    policy~,
    interning=Tokens(Interner::new()),
  )
  let fully = build_tree(
    events[1:],
    RawKind(0),
    policy~,
    interning=Full(Interner::new(), NodeInterner::new()),
  )
  assert_cst_node_parity(plain, sliced)
  assert_cst_node_parity(plain, interned)
  assert_cst_node_parity(plain, fully)
}

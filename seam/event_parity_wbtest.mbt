// event_parity_wbtest.mbt — Shared parity test corpus proving behavioral
// equivalence across build_tree, build_tree_interned, and
// build_tree_fully_interned (Issue #787).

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
fn assert_buffer_builders_parity(
  buf : EventBuffer,
  root_kind : RawKind,
  policy : CstMetadataPolicy,
) -> (CstNode, CstNode, CstNode, Interner, Interner, NodeInterner) raise {
  let plain = buf.build_tree(root_kind, policy~)
  let token_interner = Interner::new()
  let interned = buf.build_tree_interned(root_kind, token_interner, policy~)
  let full_token_interner = Interner::new()
  let full_node_interner = NodeInterner::new()
  let fully_interned = buf.build_tree_fully_interned(
    root_kind,
    full_token_interner,
    full_node_interner,
    policy~,
  )
  assert_cst_node_parity(plain, interned)
  assert_cst_node_parity(plain, fully_interned)
  (
    plain, interned, fully_interned, token_interner, full_token_interner, full_node_interner,
  )
}

///|
fn classify_builder_error(err : Error) -> String {
  match err {
    EventStreamError::UnbalancedFinish => "UnbalancedFinish"
    EventStreamError::OrphanedEvent => "OrphanedEvent"
    EventStreamError::UnbalancedStart(missing_finishes~) =>
      "UnbalancedStart(\{missing_finishes})"
    Failure(msg) =>
      if msg.contains("EventBuffer: reused node metadata policy mismatch") {
        "PolicyMismatch"
      } else {
        "Failure(\{msg})"
      }
    _ => "Other"
  }
}

///|
fn assert_buffer_builders_same_error(
  buf : EventBuffer,
  root_kind : RawKind,
  policy : CstMetadataPolicy,
  expected : String,
) -> Unit raise {
  let plain_err = try {
    let _ = buf.build_tree(root_kind, policy~)
    "Ok"
  } catch {
    err => classify_builder_error(err)
  }
  let token_interner = Interner::new()
  let interned_err = try {
    let _ = buf.build_tree_interned(root_kind, token_interner, policy~)
    "Ok"
  } catch {
    err => classify_builder_error(err)
  }
  let full_token_interner = Interner::new()
  let full_node_interner = NodeInterner::new()
  let fully_interned_err = try {
    let _ = buf.build_tree_fully_interned(
      root_kind,
      full_token_interner,
      full_node_interner,
      policy~,
    )
    "Ok"
  } catch {
    err => classify_builder_error(err)
  }
  assert_eq(plain_err, expected)
  assert_eq(interned_err, expected)
  assert_eq(fully_interned_err, expected)
}

///|
test "parity: all BufferedEvent variants, trivia/error/incomplete metadata, and marks" {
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
  let reused_mismatch = CstNode::new(
    RawKind(11),
    [
      CstElement::Token(
        CstToken::CstToken(ident, old_source.legacy_view(start=12, end=14)),
      ),
    ],
    policy~,
  )

  let current_source = "x keep  keep!"
  let buf = EventBuffer::new()

  // Unclaimed mark (BufferedTombstone) + claimed mark (mark/start_at)
  let _unclaimed = buf.mark()
  let claimed = buf.mark()
  buf.push(ParseEvent::Token(ident, current_source.legacy_view(start=0, end=1)))
  buf.push(ParseEvent::Token(ident, ""))
  buf.push_parser_synthetic_zero_width_token(ident)
  buf.start_at(claimed, RawKind(20))
  buf.push(ParseEvent::FinishNode)

  // Checkpoint + restore rolling back a speculative mark claim
  let spec_mark = buf.mark()
  let cp = buf.checkpoint()
  buf.start_at(spec_mark, RawKind(21))
  buf.push(ParseEvent::Token(ident, "discard"))
  buf.restore(cp)

  // ReuseNode (owned fallback), ReuseNodeAt (matching), ReuseNodeAt (mismatch),
  // ReuseNodeAt (out-of-bounds), ReuseNodeAt (negative offset), ReuseNodeAtUnchecked
  buf.push(ParseEvent::ReuseNode(reused_matching))
  buf.push_parser_reuse_node_rebased(reused_matching, current_source, 1)
  buf.push_parser_reuse_node_rebased(reused_mismatch, current_source, 0)
  buf.push_parser_reuse_node_rebased(reused_mismatch, current_source, 999)
  buf.push_parser_reuse_node_rebased(reused_mismatch, current_source, -1)
  buf.push_parser_reuse_node_rebased_unchecked(
    reused_matching, current_source, 7,
  )

  // Error and incomplete nodes to verify metadata propagation
  buf.push(ParseEvent::StartNode(err_kind))
  buf.push(ParseEvent::Token(ws, " "))
  buf.push(ParseEvent::FinishNode)
  buf.push(ParseEvent::StartNode(incomplete_kind))
  buf.push(ParseEvent::Token(ident, "y"))
  buf.push(ParseEvent::FinishNode)

  // Repeated single-token leaves (exercises non-interned 1-slot dedup & full interning)
  for _ in 0..<10 {
    buf.push(ParseEvent::StartNode(RawKind(30)))
    buf.push(ParseEvent::Token(ident, "dup"))
    buf.push(ParseEvent::FinishNode)
  }

  let (plain, interned, fully_interned, _, _, node_interner) = assert_buffer_builders_parity(
    buf,
    RawKind(0),
    policy,
  )
  assert_eq(plain.has_any_error, true)
  assert_true(plain.child_ends is Some(_))
  assert_true(interned.child_ends is Some(_))
  assert_true(fully_interned.child_ends is Some(_))
  assert_true(node_interner.size() > 0)

  // Verify strategy-specific backing & sharing invariants:
  // 1. Plain builder rebases matching ReuseNodeAt onto current_source
  match plain.children[2] {
    CstElement::Node(n) =>
      match n.children[1] {
        CstElement::Token(tok) =>
          assert_eq(
            physical_equal(tok.unsafe_backing_source(), current_source),
            true,
          )
        _ => abort("expected token")
      }
    _ => abort("expected node")
  }
  // 2. Interned and fully-interned builders never retain current_source on reused tokens
  for tree in [interned, fully_interned] {
    match tree.children[2] {
      CstElement::Node(n) =>
        match n.children[1] {
          CstElement::Token(tok) => {
            assert_eq(
              physical_equal(tok.unsafe_backing_source(), current_source),
              false,
            )
            assert_eq(tok.text(), "keep")
          }
          _ => abort("expected token")
        }
      _ => abort("expected node")
    }
  }
  // 3. Fully-interned shares canonical references for repeated identical nodes
  match (fully_interned.children[9], fully_interned.children[10]) {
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
  let buf = EventBuffer::new()
  buf.push(ParseEvent::ReuseNode(reused))
  buf.push_parser_reuse_node_rebased(reused, " x", 0)
  buf.push_parser_reuse_node_rebased_unchecked(reused, " x", 0)
  let (plain, _, _, _, _, _) = assert_buffer_builders_parity(
    buf,
    RawKind(0),
    build_policy,
  )
  assert_eq(plain.token_count, 3)
}

///|
test "parity: malformed event streams raise identical EventStreamError" {
  let policy = event_test_policy
  let root = RawKind(0)

  // Leading FinishNode -> UnbalancedFinish
  let buf_leading = EventBuffer::new()
  buf_leading.push(ParseEvent::FinishNode)
  assert_buffer_builders_same_error(
    buf_leading, root, policy, "UnbalancedFinish",
  )

  // Extra FinishNode after balanced node -> UnbalancedFinish
  let buf_extra = EventBuffer::new()
  buf_extra.push(ParseEvent::StartNode(RawKind(1)))
  buf_extra.push(ParseEvent::Token(RawKind(2), "a"))
  buf_extra.push(ParseEvent::FinishNode)
  buf_extra.push(ParseEvent::FinishNode)
  assert_buffer_builders_same_error(buf_extra, root, policy, "UnbalancedFinish")

  // UnbalancedStart (1 missing finish)
  let buf_unclosed1 = EventBuffer::new()
  buf_unclosed1.push(ParseEvent::StartNode(RawKind(1)))
  buf_unclosed1.push(ParseEvent::Token(RawKind(2), "a"))
  assert_buffer_builders_same_error(
    buf_unclosed1, root, policy, "UnbalancedStart(1)",
  )

  // UnbalancedStart (3 missing finishes)
  let buf_unclosed3 = EventBuffer::new()
  buf_unclosed3.push(ParseEvent::StartNode(RawKind(1)))
  buf_unclosed3.push(ParseEvent::StartNode(RawKind(2)))
  buf_unclosed3.push(ParseEvent::StartNode(RawKind(3)))
  buf_unclosed3.push(ParseEvent::Token(RawKind(4), "a"))
  assert_buffer_builders_same_error(
    buf_unclosed3, root, policy, "UnbalancedStart(3)",
  )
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

  let cases : Array[EventBuffer] = []
  let b1 = EventBuffer::new()
  b1.push(ParseEvent::Token(RawKind(3), "before"))
  b1.push(ParseEvent::ReuseNode(mismatched))
  cases.push(b1)

  let b2 = EventBuffer::new()
  b2.push(ParseEvent::Token(RawKind(3), "before"))
  b2.push_parser_reuse_node_rebased(mismatched, "x", 0)
  cases.push(b2)

  let b3 = EventBuffer::new()
  b3.push(ParseEvent::Token(RawKind(3), "before"))
  b3.push_parser_reuse_node_rebased_unchecked(mismatched, "x", 0)
  cases.push(b3)

  for buf in cases {
    assert_buffer_builders_same_error(
      buf,
      RawKind(0),
      policy_b,
      "PolicyMismatch",
    )
    // Verify interners are not polluted when preflight fails
    let interner = Interner::new()
    try {
      let _ = buf.build_tree_interned(RawKind(0), interner, policy=policy_b)
    } catch {
      _ => ()
    }
    assert_eq(interner.size(), 0)

    let interner2 = Interner::new()
    let node_interner = NodeInterner::new()
    try {
      let _ = buf.build_tree_fully_interned(
        RawKind(0),
        interner2,
        node_interner,
        policy=policy_b,
      )
    } catch {
      _ => ()
    }
    assert_eq(interner2.size(), 0)
    assert_eq(node_interner.size(), 0)
  }
}

///|
test "parity: public build_tree / build_tree_interned / build_tree_fully_interned" {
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
    ParseEvent::Tombstone,
    ParseEvent::StartNode(RawKind(20)),
    ParseEvent::Token(tok, "a"),
    ParseEvent::ReuseNode(reused),
    ParseEvent::FinishNode,
    ParseEvent::Token(tok, ""),
  ]
  let plain = build_tree(events, RawKind(0), policy~)
  let interned = build_tree_interned(
    events,
    RawKind(0),
    Interner::new(),
    policy~,
  )
  let fully = build_tree_fully_interned(
    events,
    RawKind(0),
    Interner::new(),
    NodeInterner::new(),
    policy~,
  )
  assert_cst_node_parity(plain, interned)
  assert_cst_node_parity(plain, fully)
}

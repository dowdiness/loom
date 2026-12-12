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
fn assert_buffer_builders_parity(
  buf : EventBuffer,
  root_kind : RawKind,
  policy : CstMetadataPolicy,
) -> (CstNode, CstNode, CstNode, Interner, Interner, NodeInterner) raise {
  let plain = buf.build_tree(root_kind, policy~)
  let token_interner = Interner::new()
  let interned = buf.build_tree(
    root_kind,
    policy~,
    interning=Tokens(token_interner),
  )
  let full_token_interner = Interner::new()
  let full_node_interner = NodeInterner::new()
  let fully_interned = buf.build_tree(
    root_kind,
    policy~,
    interning=Full(full_token_interner, full_node_interner),
  )
  assert_cst_node_parity(plain, interned)
  assert_cst_node_parity(plain, fully_interned)
  (
    plain, interned, fully_interned, token_interner, full_token_interner, full_node_interner,
  )
}

///|
fn assert_buffer_builders_same_error(
  buf : EventBuffer,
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
      let _ = buf.build_tree(root_kind, policy~, interning~)
      None
    } catch {
      err => Some(err)
    }
    assert_eq(actual, Some(expected))
  }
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

  // ReuseNode (owned copy) and ReuseNodeAt (validated rebase)
  buf.push(ParseEvent::ReuseNode(reused_matching))
  buf.push_parser_reuse_node_rebased(reused_matching, current_source, 1)

  // Error and incomplete nodes to verify metadata propagation
  buf.push(ParseEvent::StartNode(err_kind))
  buf.push(ParseEvent::Token(ws, " "))
  buf.push(ParseEvent::FinishNode)
  buf.push(ParseEvent::StartNode(incomplete_kind))
  buf.push(ParseEvent::Token(ident, "y"))
  buf.push(ParseEvent::FinishNode)

  // Repeated single-token leaves (exercises full interning)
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
  match (fully_interned.children[5], fully_interned.children[6]) {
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
  let (plain, _, _, _, _, _) = assert_buffer_builders_parity(
    buf,
    RawKind(0),
    build_policy,
  )
  assert_eq(plain.token_count, 2)
}

///|
test "parity: malformed event streams raise identical EventStreamError" {
  let policy = event_test_policy
  let root = RawKind(0)

  let buf_leading = EventBuffer::new()
  buf_leading.push(ParseEvent::FinishNode)
  assert_buffer_builders_same_error(
    buf_leading,
    root,
    policy,
    EventStreamError::UnbalancedFinish,
  )

  let buf_extra = EventBuffer::new()
  buf_extra.push(ParseEvent::StartNode(RawKind(1)))
  buf_extra.push(ParseEvent::Token(RawKind(2), "a"))
  buf_extra.push(ParseEvent::FinishNode)
  buf_extra.push(ParseEvent::FinishNode)
  assert_buffer_builders_same_error(
    buf_extra,
    root,
    policy,
    EventStreamError::UnbalancedFinish,
  )

  let buf_unclosed1 = EventBuffer::new()
  buf_unclosed1.push(ParseEvent::StartNode(RawKind(1)))
  buf_unclosed1.push(ParseEvent::Token(RawKind(2), "a"))
  assert_buffer_builders_same_error(
    buf_unclosed1,
    root,
    policy,
    EventStreamError::UnbalancedStart(missing_finishes=1),
  )

  let buf_unclosed3 = EventBuffer::new()
  buf_unclosed3.push(ParseEvent::StartNode(RawKind(1)))
  buf_unclosed3.push(ParseEvent::StartNode(RawKind(2)))
  buf_unclosed3.push(ParseEvent::StartNode(RawKind(3)))
  buf_unclosed3.push(ParseEvent::Token(RawKind(4), "a"))
  assert_buffer_builders_same_error(
    buf_unclosed3,
    root,
    policy,
    EventStreamError::UnbalancedStart(missing_finishes=3),
  )

  // Structural errors must also fail preflight without mutating interners.
  for buf in [buf_extra, buf_unclosed1, buf_unclosed3] {
    let interner = Interner::new()
    try {
      let _ = buf.build_tree(root, policy~, interning=Tokens(interner))
    } catch {
      _ => ()
    }
    assert_eq(interner.size(), 0)

    let interner2 = Interner::new()
    let node_interner = NodeInterner::new()
    try {
      let _ = buf.build_tree(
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

  let b1 = EventBuffer::new()
  b1.push(ParseEvent::Token(RawKind(3), "before"))
  b1.push(ParseEvent::ReuseNode(mismatched))

  let b2 = EventBuffer::new()
  b2.push(ParseEvent::Token(RawKind(3), "before"))
  b2.push_parser_reuse_node_rebased(mismatched, "x", 0)

  for buf in [b1, b2] {
    assert_buffer_builders_same_error(
      buf,
      RawKind(0),
      policy_b,
      EventStreamError::ReusePolicyMismatch,
    )
    let interner = Interner::new()
    try {
      let _ = buf.build_tree(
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
      let _ = buf.build_tree(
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
}

///|
test "parity: reuse span mismatch fails preflight before interning" {
  let tok = RawKind(2)
  let policy = CstMetadataPolicy::new([RawKind(1)])
  let old_source = "secret keep"
  let reused = CstNode::new(
    RawKind(10),
    [
      CstElement::Token(
        CstToken::CstToken(tok, old_source.legacy_view(start=7, end=11)),
      ),
    ],
    policy~,
  )
  let current_source = ">>> nope <<<"

  let b_mismatch = EventBuffer::new()
  b_mismatch.push(ParseEvent::Token(tok, "before"))
  b_mismatch.push_parser_reuse_node_rebased(reused, current_source, 4)

  let b_oob = EventBuffer::new()
  b_oob.push(ParseEvent::Token(tok, "before"))
  b_oob.push_parser_reuse_node_rebased(reused, current_source, 999)

  let b_neg = EventBuffer::new()
  b_neg.push(ParseEvent::Token(tok, "before"))
  b_neg.push_parser_reuse_node_rebased(reused, current_source, -1)

  for buf in [b_mismatch, b_oob, b_neg] {
    assert_buffer_builders_same_error(
      buf,
      RawKind(0),
      policy,
      EventStreamError::ReuseSpanMismatch,
    )
    let interner = Interner::new()
    try {
      let _ = buf.build_tree(RawKind(0), policy~, interning=Tokens(interner))
    } catch {
      _ => ()
    }
    assert_eq(interner.size(), 0)

    let interner2 = Interner::new()
    let node_interner = NodeInterner::new()
    try {
      let _ = buf.build_tree(
        RawKind(0),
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

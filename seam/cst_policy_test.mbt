///|
test "CstNode public construction copies children and exposes read-only metadata" {
  let policy = @seam.CstMetadataPolicy::new([RawKind(2)])
  let children : Array[@seam.CstElement] = [
    Token(@seam.CstToken::CstToken(RawKind(1), "x")),
  ]
  let node = @seam.CstNode::new(RawKind(10), children, policy~)
  children[0] = Token(@seam.CstToken::CstToken(RawKind(2), " "))
  assert_eq(node.kind(), RawKind(10))
  assert_eq(node.text_len(), 1)
  assert_eq(node.token_count(), 1)
  assert_false(node.has_any_error())
  assert_eq(node.elements().length(), 1)
  assert_eq(node.elements()[0].kind(), RawKind(1))
}

///|
fn expect_policy_failure(run : () -> Unit raise) -> Unit raise {
  let mut caught = false
  try run() catch {
    Failure::Failure(_) => caught = true
    _ => fail("expected policy mismatch Failure")
  } noraise {
    _ => ()
  }
  assert_true(caught)
}

///|
test "equivalent policies compose while role-swapped policies fail" {
  let error_kind : @seam.RawKind = RawKind(90)
  let incomplete_kind : @seam.RawKind = RawKind(91)
  let child_policy = @seam.CstMetadataPolicy::new(
    [RawKind(3), RawKind(1), RawKind(3)],
    error_kind=Some(error_kind),
    incomplete_kind=Some(incomplete_kind),
  )
  let equivalent = @seam.CstMetadataPolicy::new(
    [RawKind(1), RawKind(3)],
    error_kind=Some(error_kind),
    incomplete_kind=Some(incomplete_kind),
  )
  let swapped = @seam.CstMetadataPolicy::new(
    [RawKind(1), RawKind(3)],
    error_kind=Some(incomplete_kind),
    incomplete_kind=Some(error_kind),
  )
  let child = @seam.CstNode::new(RawKind(2), [], policy=child_policy)
  let parent = @seam.CstNode::new(
    @seam.RawKind(1),
    [@seam.CstElement::Node(child)],
    policy=equivalent,
  )
  assert_eq(parent.elements().length(), 1)
  expect_policy_failure(() => {
    let _ = @seam.CstNode::new(
      RawKind(1),
      [@seam.CstElement::Node(child)],
      policy=swapped,
    )
  })
  assert_eq(child.kind(), RawKind(2))
}

///|
test "trivia and error classification axes overlap" {
  let signal : @seam.RawKind = RawKind(7)
  let policy = @seam.CstMetadataPolicy::new([signal], error_kind=Some(signal))
  let node = @seam.CstNode::new(
    RawKind(1),
    [@seam.CstElement::Token(@seam.CstToken::CstToken(signal, "?"))],
    policy~,
  )
  assert_eq(node.token_count(), 0)
  assert_true(node.has_any_error())
}

///|
test "replacement and map preserve the receiver metadata domain" {
  let receiver_policy = @seam.CstMetadataPolicy::new([RawKind(8)])
  let foreign_policy = @seam.CstMetadataPolicy::new([RawKind(9)])
  let receiver = @seam.CstNode::new(
    RawKind(1),
    [@seam.CstElement::Token(@seam.CstToken::CstToken(RawKind(2), "x"))],
    policy=receiver_policy,
  )
  let foreign = @seam.CstNode::new(RawKind(3), [], policy=foreign_policy)
  expect_policy_failure(() => {
    let _ = @seam.CstElement::Node(receiver).map(_ => {
      @seam.CstElement::Node(foreign)
    })
  })
  assert_eq(receiver.text_len(), 1)
}

///|
test "build_tree policy preflight leaves events and interners reusable" {
  let source_policy = @seam.CstMetadataPolicy::new([RawKind(8)])
  let foreign_policy = @seam.CstMetadataPolicy::new([RawKind(9)])
  let reused = @seam.CstNode::new(
    RawKind(2),
    [@seam.CstElement::Token(@seam.CstToken::CstToken(RawKind(3), "x"))],
    policy=source_policy,
  )
  let events : Array[@seam.ParseEvent] = [
    @seam.ParseEvent::Token(RawKind(4), "y"),
    @seam.ParseEvent::ReuseNode(reused),
  ]
  let interner = @seam.Interner::new()
  let node_interner = @seam.NodeInterner::new()
  for
    interning in [
      @seam.Interning::Disabled,
      @seam.Interning::Tokens(interner),
      @seam.Interning::Full(interner, node_interner),
    ] {
    let err : @seam.EventStreamError? = try {
      let _ = @seam.build_tree(
        events,
        @seam.RawKind(1),
        policy=foreign_policy,
        interning~,
      )
      None
    } catch {
      e => Some(e)
    }
    assert_eq(err, Some(@seam.EventStreamError::ReusePolicyMismatch))
  }
  assert_eq(events.length(), 2)
  assert_eq(interner.size(), 0)
  assert_eq(node_interner.size(), 0)
  let recovered = @seam.build_tree(
    events,
    @seam.RawKind(1),
    policy=source_policy,
    interning=Full(interner, node_interner),
  )
  assert_eq(recovered.text_len(), 2)
  assert_true(interner.size() > 0)
  assert_true(node_interner.size() > 0)
}

///|
test "CstNode public construction copies children and exposes read-only metadata" {
  let policy = @seam.SyntaxPolicy(trivia_kinds=[@seam.RawKind(2)])
  let children : Array[@seam.CstElement] = [
    Token(@seam.CstToken::CstToken(@seam.RawKind(1), "x")),
  ]
  let node = @seam.CstNode(@seam.RawKind(10), children, policy~)
  children[0] = Token(@seam.CstToken::CstToken(@seam.RawKind(2), " "))
  assert_eq(node.kind(), @seam.RawKind(10))
  assert_eq(node.text_len(), 1)
  assert_eq(node.token_count(), 1)
  assert_false(node.contains_error())
  assert_eq(node.elements().length(), 1)
  assert_eq(node.elements()[0].kind(), @seam.RawKind(1))
}

///|
fn expect_policy_failure(run : () -> Unit raise) -> Unit raise {
  let mut caught = false
  try run() catch {
    @seam.SyntaxPolicyError::PolicyMismatch => caught = true
    _ => fail("expected SyntaxPolicyError::PolicyMismatch")
  } noraise {
    _ => ()
  }
  assert_true(caught)
}

///|
test "equivalent policies compose while role-swapped policies fail" {
  let error_kind : @seam.RawKind = @seam.RawKind(90)
  let incomplete_kind : @seam.RawKind = @seam.RawKind(91)
  let child_policy = @seam.SyntaxPolicy(
    trivia_kinds=[@seam.RawKind(3), @seam.RawKind(1), @seam.RawKind(3)],
    error_kinds=[error_kind],
    incomplete_kind~,
  )
  let equivalent = @seam.SyntaxPolicy(
    trivia_kinds=[@seam.RawKind(1), @seam.RawKind(3)],
    error_kinds=[error_kind],
    incomplete_kind~,
  )
  let swapped = @seam.SyntaxPolicy(
    trivia_kinds=[@seam.RawKind(1), @seam.RawKind(3)],
    error_kinds=[incomplete_kind],
    incomplete_kind=error_kind,
  )
  let child = @seam.CstNode(@seam.RawKind(2), [], policy=child_policy)
  let parent = @seam.CstNode(
    @seam.RawKind(1),
    [@seam.CstElement::Node(child)],
    policy=equivalent,
  )
  assert_eq(parent.elements().length(), 1)
  expect_policy_failure(() => {
    let _ = @seam.CstNode(
      @seam.RawKind(1),
      [@seam.CstElement::Node(child)],
      policy=swapped,
    )
  })
  assert_eq(child.kind(), @seam.RawKind(2))
}

///|
test "trivia and error classification axes overlap" {
  let signal : @seam.RawKind = @seam.RawKind(7)
  let policy = @seam.SyntaxPolicy(trivia_kinds=[signal], error_kinds=[signal])
  let node = @seam.CstNode(
    @seam.RawKind(1),
    [@seam.CstElement::Token(@seam.CstToken::CstToken(signal, "?"))],
    policy~,
  )
  assert_eq(node.token_count(), 0)
  assert_true(node.contains_error())
}

///|
test "replacement and map preserve the receiver metadata domain" {
  let receiver_policy = @seam.SyntaxPolicy(trivia_kinds=[@seam.RawKind(8)])
  let foreign_policy = @seam.SyntaxPolicy(trivia_kinds=[@seam.RawKind(9)])
  let receiver = @seam.CstNode(
    @seam.RawKind(1),
    [@seam.CstElement::Token(@seam.CstToken::CstToken(@seam.RawKind(2), "x"))],
    policy=receiver_policy,
  )
  let foreign = @seam.CstNode(@seam.RawKind(3), [], policy=foreign_policy)
  expect_policy_failure(() => {
    let _ = @seam.CstElement::Node(receiver).rewrite(_ => {
      @seam.CstElement::Node(foreign)
    })
  })
  assert_eq(receiver.text_len(), 1)
}

///|
test "TreeBuilder::reuse_node rejects foreign policy without mutating interners" {
  let source_policy = @seam.SyntaxPolicy(trivia_kinds=[@seam.RawKind(8)])
  let foreign_policy = @seam.SyntaxPolicy(trivia_kinds=[@seam.RawKind(9)])
  let reused = @seam.CstNode(
    @seam.RawKind(2),
    [@seam.CstElement::Token(@seam.CstToken::CstToken(@seam.RawKind(3), "x"))],
    policy=source_policy,
  )
  let interner = @seam.TokenInterner()
  let node_interner = @seam.NodeInterner()
  for
    interning in [
      @seam.Interning::Disabled,
      @seam.Interning::Tokens(interner),
      @seam.Interning::Full(interner, node_interner),
    ] {
    let builder = @seam.TreeBuilder(
      @seam.RawKind(1),
      policy=foreign_policy,
      interning~,
    )
    let err : @seam.TreeBuilderError? = try {
      builder.reuse_node(reused)
      None
    } catch {
      e => Some(e)
    }
    assert_eq(err, Some(@seam.TreeBuilderError::ReusePolicyMismatch))
  }
  assert_eq(interner.size(), 0)
  assert_eq(node_interner.size(), 0)
  let builder = @seam.TreeBuilder(
    @seam.RawKind(1),
    policy=source_policy,
    interning=Full(interner, node_interner),
  )
  builder.token(@seam.RawKind(4), "y")
  builder.reuse_node(reused)
  let recovered = builder.finish()
  assert_eq(recovered.text_len(), 2)
  assert_true(interner.size() > 0)
  assert_true(node_interner.size() > 0)
}

///|
test "SyntaxPolicy exposes read-only fields and CstNode::policy" {
  let ws = @seam.RawKind(10)
  let err_k = @seam.RawKind(11)
  let inc_k = @seam.RawKind(12)
  let policy = @seam.SyntaxPolicy(
    trivia_kinds=[ws],
    error_kinds=[err_k],
    incomplete_kind=inc_k,
  )
  assert_eq(policy.trivia_kinds().length(), 1)
  assert_eq(policy.trivia_kinds()[0], ws)
  assert_eq(policy.error_kinds(), [err_k])
  assert_eq(policy.incomplete_kind(), Some(inc_k))
  let builder = @seam.TreeBuilder(@seam.RawKind(1), policy~)
  builder.token(@seam.RawKind(2), "x")
  let root = builder.finish()
  assert_eq(root.policy(), policy)
}

///|
test "SyntaxPolicy error_kinds supports 0, 1, 2, and 3+ kinds with canonical equality" {
  let k0 = @seam.RawKind(10)
  let k1 = @seam.RawKind(20)
  let k2 = @seam.RawKind(30)
  let k3 = @seam.RawKind(40)
  let inc = @seam.RawKind(50)
  let other = @seam.RawKind(99)

  // 0 error kinds
  let p0 = @seam.SyntaxPolicy()
  assert_true(p0.trivia_kinds().is_empty())
  assert_false(p0.is_trivia(k0))
  assert_false(p0.is_error(k0))
  assert_false(p0.is_incomplete(inc))
  assert_false(p0.is_error_or_incomplete(k0))
  assert_eq(p0.error_kinds(), [])

  // 1 error kind
  let p1 = @seam.SyntaxPolicy(error_kinds=[k0])
  assert_true(p1.is_error(k0))
  assert_false(p1.is_error(k1))
  assert_true(p1.is_error_or_incomplete(k0))
  assert_eq(p1.error_kinds(), [k0])

  // 2 error kinds (unsorted + duplicate canonicalizes)
  let p2a = @seam.SyntaxPolicy(error_kinds=[k1, k0, k1], incomplete_kind=inc)
  let p2b = @seam.SyntaxPolicy(error_kinds=[k0, k1], incomplete_kind=inc)
  assert_eq(p2a, p2b)
  assert_eq(p2a.error_kinds(), [k0, k1])
  assert_true(p2a.is_error(k0))
  assert_true(p2a.is_error(k1))
  assert_false(p2a.is_error(k2))
  assert_false(p2a.is_error(inc))
  assert_true(p2a.is_incomplete(inc))
  assert_true(p2a.is_error_or_incomplete(k0))
  assert_true(p2a.is_error_or_incomplete(k1))
  assert_true(p2a.is_error_or_incomplete(inc))
  assert_false(p2a.is_error_or_incomplete(other))

  // 3+ error kinds (fallback to array scan)
  let p3 = @seam.SyntaxPolicy(error_kinds=[k2, k0, k3, k1, k0])
  assert_eq(p3.error_kinds(), [k0, k1, k2, k3])
  assert_true(p3.is_error(k0))
  assert_true(p3.is_error(k1))
  assert_true(p3.is_error(k2))
  assert_true(p3.is_error(k3))
  assert_false(p3.is_error(other))
}

///|
test "CstNode and SyntaxNode detect bare ErrorToken when error_kinds includes both" {
  let root_k = @seam.RawKind(1)
  let err_node_k = @seam.RawKind(2)
  let err_tok_k = @seam.RawKind(3)
  let ok_tok_k = @seam.RawKind(4)
  let policy = @seam.SyntaxPolicy(error_kinds=[err_node_k, err_tok_k])

  let builder = @seam.TreeBuilder(root_k, policy~)
  builder.token(ok_tok_k, "ok")
  builder.token(err_tok_k, "!")
  let cst = builder.finish()
  assert_true(cst.contains_error())

  let syntax = @seam.SyntaxNode(cst)
  assert_eq(syntax.policy(), policy)
  assert_true(syntax.contains_error())
}

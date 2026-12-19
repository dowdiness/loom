///|
test "SyntaxPolicy normalizes trivia as a set and preserves roles" {
  let error_kind = RawKind(90)
  let incomplete_kind = RawKind(91)
  let left = SyntaxPolicy(
    trivia_kinds=[RawKind(3), RawKind(1), RawKind(3)],
    error_kind~,
    incomplete_kind~,
  )
  let reordered = SyntaxPolicy(
    trivia_kinds=[RawKind(1), RawKind(3)],
    error_kind~,
    incomplete_kind~,
  )
  let swapped = SyntaxPolicy(
    trivia_kinds=[RawKind(1), RawKind(3)],
    error_kind=incomplete_kind,
    incomplete_kind=error_kind,
  )
  assert_true(policy_equal(left, reordered))
  assert_eq(left.semantic_hash, reordered.semantic_hash)
  assert_false(policy_equal(left, swapped))
}

///|
test "SyntaxPolicy canonicalizes semantic-empty construction" {
  let shared = SyntaxPolicy()
  let repeated = SyntaxPolicy()
  let constructed = SyntaxPolicy()
  assert_true(physical_equal(shared, repeated))
  assert_true(physical_equal(shared, constructed))
}

///|
test "SyntaxPolicy implements Eq and Default" {
  let def : SyntaxPolicy = Default::default()
  assert_eq(def, SyntaxPolicy())
  let a = SyntaxPolicy(
    trivia_kinds=[RawKind(2), RawKind(1)],
    error_kind=RawKind(9),
  )
  let b = SyntaxPolicy(
    trivia_kinds=[RawKind(1), RawKind(2)],
    error_kind=RawKind(9),
  )
  let c = SyntaxPolicy(trivia_kinds=[RawKind(1)], incomplete_kind=RawKind(9))
  assert_eq(a, b)
  assert_not_eq(a, c)
}

///|
fn error_policy(error_kind : RawKind) -> SyntaxPolicy {
  SyntaxPolicy(error_kind~)
}

///|
fn make_error_bearing_node(
  error_kind : RawKind,
  policy : SyntaxPolicy,
) -> CstNode raise SyntaxPolicyError {
  let error_token = CstElement::Token(CstToken::CstToken(error_kind, "?"))
  CstNode(RawKind(1), [error_token], policy~)
}

///|
test "metadata policy: map preserves receiver classification" {
  let error_kind = RawKind(99)
  let policy = error_policy(error_kind)
  let original = make_error_bearing_node(error_kind, policy)
  let rebuilt = CstElement::Node(original).rewrite(element => element)
  guard rebuilt is CstElement::Node(node) else { fail("expected node") }
  assert_true(node.contains_error)
  assert_true(policy_equal(node.policy, policy))
}

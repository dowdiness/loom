///|
test "CstMetadataPolicy normalizes trivia as a set and preserves roles" {
  let error_kind = RawKind(90)
  let incomplete_kind = RawKind(91)
  let left = CstMetadataPolicy(
    [RawKind(3), RawKind(1), RawKind(3)],
    error_kind~,
    incomplete_kind~,
  )
  let reordered = CstMetadataPolicy(
    [RawKind(1), RawKind(3)],
    error_kind~,
    incomplete_kind~,
  )
  let swapped = CstMetadataPolicy(
    [RawKind(1), RawKind(3)],
    error_kind=incomplete_kind,
    incomplete_kind=error_kind,
  )
  assert_true(policy_equal(left, reordered))
  assert_eq(left.semantic_hash, reordered.semantic_hash)
  assert_false(policy_equal(left, swapped))
}

///|
test "CstMetadataPolicy canonicalizes semantic-empty construction" {
  let shared = CstMetadataPolicy::unclassified()
  let repeated = CstMetadataPolicy::unclassified()
  let constructed = CstMetadataPolicy([])
  assert_true(physical_equal(shared, repeated))
  assert_true(physical_equal(shared, constructed))
}

///|
test "CstMetadataPolicy implements Eq and Default" {
  let def : CstMetadataPolicy = Default::default()
  assert_eq(def, CstMetadataPolicy::unclassified())
  let a = CstMetadataPolicy([RawKind(2), RawKind(1)], error_kind=RawKind(9))
  let b = CstMetadataPolicy([RawKind(1), RawKind(2)], error_kind=RawKind(9))
  let c = CstMetadataPolicy([RawKind(1)], incomplete_kind=RawKind(9))
  assert_eq(a, b)
  assert_not_eq(a, c)
}

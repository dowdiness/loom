///|
test "document update match validation rejects duplicate and invalid indexes" {
  assert_eq(validated_document_update_matches([Some(0), Some(0)], Some(2)), [
    None,
    None,
  ])
  assert_eq(validated_document_update_matches([Some(0), Some(2)], Some(2)), [
    None,
    None,
  ])
  assert_eq(validated_document_update_matches([Some(1), Some(0)], Some(2)), [
    Some(1),
    Some(0),
  ])
}


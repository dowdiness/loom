///|
const POLICY_HASH_SEED : Int32 = 1129534544

///|
/// Immutable classification contract for cached CST metadata.
///
/// Trivia kinds are stored as a canonical sorted set. Error and incomplete
/// kinds are role-bearing slots and therefore remain distinct.
#derive(Debug)
pub struct SyntaxPolicy {
  trivia_kinds : ReadOnlyArray[RawKind]
  error_kind : RawKind?
  incomplete_kind : RawKind?
  priv semantic_hash : Int32
}

///|
fn hash_optional_kind(hash : Int32, kind : RawKind?) -> Int32 {
  match kind {
    None => combine_hash(hash, 0)
    Some(RawKind(value)) => combine_hash(combine_hash(hash, 1), value)
  }
}

///|
fn policy_hash(
  trivia_kinds : ReadOnlyArray[RawKind],
  error_kind : RawKind?,
  incomplete_kind : RawKind?,
) -> Int32 {
  let mut hash = combine_hash(POLICY_HASH_SEED, trivia_kinds.length())
  for raw_kind in trivia_kinds {
    let RawKind(kind) = raw_kind
    hash = combine_hash(hash, kind)
  }
  hash = hash_optional_kind(combine_hash(hash, 1), error_kind)
  hash_optional_kind(combine_hash(hash, 2), incomplete_kind)
}

///|
fn normalize_trivia_kinds(
  trivia_kinds : ArrayView[RawKind],
) -> ReadOnlyArray[RawKind] {
  let sorted = trivia_kinds.to_owned()
  sorted.sort()
  let canonical : Array[RawKind] = Array(capacity=sorted.length())
  for kind in sorted {
    if canonical.is_empty() || canonical[canonical.length() - 1] != kind {
      canonical.push(kind)
    }
  }
  ReadOnlyArray::from_array(canonical)
}

///|
let empty_policy : SyntaxPolicy = {
  trivia_kinds: [],
  error_kind: None,
  incomplete_kind: None,
  semantic_hash: policy_hash([], None, None),
}

///|
/// Create an immutable CST metadata policy.
///
/// The input trivia slice is copied, sorted, and deduplicated. A semantically
/// empty policy canonicalizes to the package-level unclassified value.
pub fn SyntaxPolicy::SyntaxPolicy(
  trivia_kinds~ : ArrayView[RawKind] = [],
  error_kind? : RawKind,
  incomplete_kind? : RawKind,
) -> SyntaxPolicy {
  let canonical = normalize_trivia_kinds(trivia_kinds)
  if canonical.is_empty() && error_kind is None && incomplete_kind is None {
    return empty_policy
  }
  {
    trivia_kinds: canonical,
    error_kind,
    incomplete_kind,
    semantic_hash: policy_hash(canonical, error_kind, incomplete_kind),
  }
}

///|
pub impl Default for SyntaxPolicy with fn default() {
  empty_policy
}

///|
pub impl Eq for SyntaxPolicy with fn equal(self, other) {
  if physical_equal(self, other) {
    return true
  }
  if self.semantic_hash != other.semantic_hash ||
    self.error_kind != other.error_kind ||
    self.incomplete_kind != other.incomplete_kind ||
    self.trivia_kinds.length() != other.trivia_kinds.length() {
    return false
  }
  for index in 0..<self.trivia_kinds.length() {
    if self.trivia_kinds[index] != other.trivia_kinds[index] {
      return false
    }
  }
  true
}

///|
fn SyntaxPolicy::is_trivia(self : SyntaxPolicy, kind : RawKind) -> Bool {
  self.trivia_kinds.contains(kind)
}

///|
fn SyntaxPolicy::is_error_or_incomplete(
  self : SyntaxPolicy,
  kind : RawKind,
) -> Bool {
  (match self.error_kind {
    Some(error_kind) => kind == error_kind
    None => false
  }) ||
  (match self.incomplete_kind {
    Some(incomplete_kind) => kind == incomplete_kind
    None => false
  })
}

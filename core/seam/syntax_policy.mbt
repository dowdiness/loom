///|
const PolicyHashSeed : Int32 = 1129534544

///|
/// Immutable classification contract for cached CST metadata.
///
/// Trivia and error kinds are stored as canonical sorted sets. Error and
/// incomplete kinds are role-bearing slots and therefore remain distinct.
#derive(Debug)
struct SyntaxPolicy {
  trivia_kinds : ReadOnlyArray[RawKind]
  error_kinds : ReadOnlyArray[RawKind]
  error_count : Int32
  error_0 : RawKind
  error_1 : RawKind
  incomplete_kind : RawKind?
  semantic_hash : Int32
}

///|
fn hash_optional_kind(hash : Int32, kind : RawKind?) -> Int32 {
  match kind {
    None => combine_hash(hash, 0)
    Some(RawKind(value)) => combine_hash(combine_hash(hash, 1), value)
  }
}

///|
fn hash_kind_set(hash : Int32, kinds : ReadOnlyArray[RawKind]) -> Int32 {
  let mut h = combine_hash(hash, kinds.length())
  for raw_kind in kinds {
    let RawKind(kind) = raw_kind
    h = combine_hash(h, kind)
  }
  h
}

///|
fn policy_hash(
  trivia_kinds : ReadOnlyArray[RawKind],
  error_kinds : ReadOnlyArray[RawKind],
  incomplete_kind : RawKind?,
) -> Int32 {
  let mut hash = hash_kind_set(PolicyHashSeed, trivia_kinds)
  hash = hash_kind_set(combine_hash(hash, 1), error_kinds)
  hash_optional_kind(combine_hash(hash, 2), incomplete_kind)
}

///|
fn normalize_kinds(kinds : ArrayView[RawKind]) -> ReadOnlyArray[RawKind] {
  if kinds.length() == 0 {
    return []
  }
  let sorted = kinds.to_owned()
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
  error_kinds: [],
  error_count: 0,
  error_0: RawKind(0),
  error_1: RawKind(0),
  incomplete_kind: None,
  semantic_hash: policy_hash([], [], None),
}

///|
/// Create an immutable CST metadata policy.
///
/// The input trivia and error slices are copied, sorted, and deduplicated.
/// A semantically empty policy canonicalizes to the package-level unclassified value.
pub fn SyntaxPolicy::SyntaxPolicy(
  trivia_kinds~ : ArrayView[RawKind] = [],
  error_kinds~ : ArrayView[RawKind] = [],
  incomplete_kind? : RawKind,
) -> SyntaxPolicy {
  let canonical_trivia = normalize_kinds(trivia_kinds)
  let canonical_errors = normalize_kinds(error_kinds)
  if canonical_trivia.is_empty() &&
    canonical_errors.is_empty() &&
    incomplete_kind is None {
    return empty_policy
  }
  let error_count = canonical_errors.length()
  let error_0 = if error_count > 0 { canonical_errors[0] } else { RawKind(0) }
  let error_1 = if error_count > 1 { canonical_errors[1] } else { RawKind(0) }
  {
    trivia_kinds: canonical_trivia,
    error_kinds: canonical_errors,
    error_count,
    error_0,
    error_1,
    incomplete_kind,
    semantic_hash: policy_hash(
      canonical_trivia, canonical_errors, incomplete_kind,
    ),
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
    self.incomplete_kind != other.incomplete_kind ||
    self.trivia_kinds.length() != other.trivia_kinds.length() ||
    self.error_kinds.length() != other.error_kinds.length() {
    return false
  }
  for index in 0..<self.trivia_kinds.length() {
    if self.trivia_kinds[index] != other.trivia_kinds[index] {
      return false
    }
  }
  for index in 0..<self.error_kinds.length() {
    if self.error_kinds[index] != other.error_kinds[index] {
      return false
    }
  }
  true
}

///|
/// Return the canonical sorted, deduplicated trivia kinds.
pub fn SyntaxPolicy::trivia_kinds(
  self : SyntaxPolicy,
) -> ReadOnlyArray[RawKind] {
  self.trivia_kinds
}

///|
/// Return the canonical sorted, deduplicated error kinds.
pub fn SyntaxPolicy::error_kinds(self : SyntaxPolicy) -> ReadOnlyArray[RawKind] {
  self.error_kinds
}

///|
/// Return the incomplete sentinel kind, if configured.
pub fn SyntaxPolicy::incomplete_kind(self : SyntaxPolicy) -> RawKind? {
  self.incomplete_kind
}

///|
/// True when this policy classifies at least one kind as trivia.
pub fn SyntaxPolicy::has_trivia(self : SyntaxPolicy) -> Bool {
  !self.trivia_kinds.is_empty()
}

///|
/// True when `kind` is classified as trivia under this policy.
pub fn SyntaxPolicy::is_trivia(self : SyntaxPolicy, kind : RawKind) -> Bool {
  self.trivia_kinds.contains(kind)
}

///|
/// True when `kind` is classified as an error kind under this policy.
pub fn SyntaxPolicy::is_error(self : SyntaxPolicy, kind : RawKind) -> Bool {
  match self.error_count {
    0 => false
    1 => kind == self.error_0
    2 => kind == self.error_0 || kind == self.error_1
    _ => self.error_kinds.contains(kind)
  }
}

///|
/// True when `kind` matches this policy's incomplete sentinel kind.
pub fn SyntaxPolicy::is_incomplete(self : SyntaxPolicy, kind : RawKind) -> Bool {
  match self.incomplete_kind {
    Some(incomplete_kind) => kind == incomplete_kind
    None => false
  }
}

///|
/// True when `kind` is classified as either an error or incomplete kind.
pub fn SyntaxPolicy::is_error_or_incomplete(
  self : SyntaxPolicy,
  kind : RawKind,
) -> Bool {
  self.is_error(kind) || self.is_incomplete(kind)
}

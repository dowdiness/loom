///|
/// Language-independent node kind (equivalent to rowan's RawSyntaxKind).
/// Each language defines its own enum and converts to/from RawKind via to_raw()/from_raw().
#derive(Eq, Hash, Compare, Debug)
pub(all) struct RawKind(Int32)

///|
pub impl Show for RawKind with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
/// A leaf token in the CST.
///
/// ## Invariants
///
/// - `source`, `start`, and `end` identify this token's text as a span into a
///   source string. The constructor records the incoming `StringView` directly,
///   so lexing can build tokens without copying substrings.
/// - `source_backed` distinguishes lexer/source tokens from parser-synthetic
///   placeholders. Token equality and hashing include this provenance so node
///   interning cannot collapse parser placeholders with lexer tokens.
/// - `hash` is a stable structural hash computed from `kind` and `text()`
///   at construction time by `CstToken::CstToken`. It is used as the fast-path
///   for `Eq` and as the `Hash` trait output (see stability guarantees on
///   the `Eq` and `Hash` impls below).
/// - `hash`, `kind`, `source`, `start`, `end`, and `source_backed` are frozen
///   after construction. Package internals must never mutate these fields after
///   construction; doing so invalidates the equality and hash semantics.
#derive(Debug(ignore=[String]))
struct CstToken {
  kind : RawKind
  source : String
  start : Int32
  end : Int32
  hash : Int32
  source_backed : Bool
}

///|
/// Create a CstToken. Hash is computed from kind and text.
pub fn[K : ToRawKind] CstToken::CstToken(
  kind : K,
  text : StringView,
) -> CstToken {
  let kind = kind.to_raw()
  let RawKind(raw_kind) = kind
  let hash = combine_hash(combine_hash(raw_kind, string_hash(text)), 1)
  let start = text.start_offset()
  {
    kind,
    source: text.data(),
    start,
    end: start + text.length(),
    hash,
    source_backed: true,
  }
}

///|
fn CstToken::placeholder(kind : RawKind) -> CstToken {
  let text = ""
  let RawKind(raw_kind) = kind
  let hash = combine_hash(combine_hash(raw_kind, string_hash(text)), 0)
  { kind, source: text, start: 0, end: 0, hash, source_backed: false, }
}

///|
/// Return the language-agnostic kind of this token.
pub fn CstToken::kind(self : CstToken) -> RawKind {
  self.kind
}

///|
/// Return true when this token came from a source-backed lexer span rather
/// than a parser-synthetic placeholder.
///
/// STABLE TOKEN-PROVENANCE API (#226): this is the supported way to distinguish
/// lexer/source tokens from parser-inserted zero-width recovery placeholders.
/// The predicate does not expose backing-source ownership; use `text()` for
/// token content, and use structural `SyntaxToken` offsets when you need a
/// token's position in a tree.
pub fn CstToken::is_source_backed(self : CstToken) -> Bool {
  self.source_backed
}

///|
/// True when this token does not retain any characters outside its own span
/// (either a synthetic zero-width token or backed by an exact-length string).
fn CstToken::is_detached(self : CstToken) -> Bool {
  !self.source_backed || (self.start == 0 && self.end == self.source.length())
}

///|
/// Return this token's text as a zero-copy view into `source`.
pub fn CstToken::text(self : CstToken) -> StringView {
  self.source.unsafe_view(start=self.start, end=self.end)
}

///|
/// Number of UTF-16 code units in this token's text span.
pub fn CstToken::text_len(self : CstToken) -> Int32 {
  self.end - self.start
}

///|
/// **Stability guarantee:** Two `CstToken`s are equal iff they have the same
/// `kind`, same `text()`, and same source-backed/synthetic provenance. The
/// cached `hash` is compared first as a fast rejection path; a hash match does
/// NOT skip the kind/text/provenance comparison.
/// This behavior is stable across versions.
///
/// ## Why `physical_equal` comes first
///
/// When callers use the `TokenInterner`, all tokens with the same `(kind, text)`
/// share one canonical heap object. When the node interner
/// later compares two `CstNode`s that were built from interned tokens, the
/// token children are already the *same* canonical reference.
/// `physical_equal` turns that O(len) string comparison into O(1).
///
/// Without this fast-path, deeply nested trees (e.g. 320-deep let chains)
/// suffered O(n²) total equality cost because every `CstNode::Eq` call
/// recursively compared all descendant tokens by value.
/// See ADR `docs/decisions/2026-03-14-physical-equal-interner.md`.
pub impl Eq for CstToken with fn equal(self, other) {
  if physical_equal(self, other) {
    return true
  }
  if self.hash != other.hash {
    return false
  }
  self.kind == other.kind &&
  self.source_backed == other.source_backed &&
  self.text() == other.text()
}

///|
/// **Stability guarantee:** The `Hash` output is the cached structural hash
/// (`combine_hash(combine_hash(RawKind.inner, string_hash(text())), provenance)`).
/// This value is stable as long as `combine_hash` and `string_hash` are stable.
pub impl Hash for CstToken with fn hash_combine(self, hasher) {
  hasher.combine_int(self.hash)
}

///|
pub impl Show for CstToken with fn output(self, logger) {
  logger.write_string("CstToken(")
  Show::output(self.kind, logger)
  logger.write_string(", ")
  Show::output(self.text(), logger)
  logger.write_string(")")
}

///|
#derive(Debug)
pub(all) enum CstElement {
  Token(CstToken)
  Node(CstNode)
}

///|
/// Total UTF-16 code-unit length of this element's text.
pub fn CstElement::text_len(self : CstElement) -> Int32 {
  match self {
    Token(token) => token.text_len()
    Node(node) => node.text_len
  }
}

///|
/// The kind of the contained token or node.
pub fn CstElement::kind(self : CstElement) -> RawKind {
  match self {
    Token(token) => token.kind
    Node(node) => node.kind
  }
}

///|
pub impl Eq for CstElement with fn equal(self, other) {
  match (self, other) {
    (Token(left), Token(right)) => left == right
    (Node(left), Node(right)) => left == right
    _ => false
  }
}

///|
/// Include a variant tag to reduce cross-variant collisions.
/// This is intentionally different from element_hash():
/// - element_hash() is used only for internal cached structural hashing in CstNode::new
/// - Hash trait output adds a variant tag for safer external hash-table usage
pub impl Hash for CstElement with fn hash_combine(self, hasher) {
  hasher.combine_int(element_hash(self))
}

///|
pub impl Show for CstElement with fn output(self, logger) {
  match self {
    Token(token) => Show::output(token, logger)
    Node(node) => Show::output(node, logger)
  }
}

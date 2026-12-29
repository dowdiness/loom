///|
/// How a grammar finds the names that a document defines, for text whose
/// meaning depends on a definition anywhere in the document, even behind it.
///
/// Pass it to `Language` or `Language::stateful` and ask with
/// `SyntaxContext::is_defined`. A full parse reads the document twice: once
/// to collect the names (see `SyntaxContext::collecting_definitions`) and once
/// with them. An incremental parse starts with the names of the previous
/// revision and parses again only the nodes that asked for a name whose
/// definition appeared or went away, and the nodes around those.
struct Definitions {
  names : (@seam.CstNode) -> Set[String]
  may_occur : (String) -> Bool
}

///|
/// `names` lists the names that a parsed document defines. It must return the
/// same names for the tree of a collecting parse and for the final tree, so
/// whether something is a definition must not depend on any answer of
/// `SyntaxContext::is_defined`.
///
/// `may_occur` is a quick test of the source text. Where it returns `false`,
/// the document defines nothing and is read only once.
pub fn Definitions::Definitions(
  names~ : (@seam.CstNode) -> Set[String],
  may_occur~ : (String) -> Bool = _ => true,
) -> Definitions {
  { names, may_occur, }
}

///|
/// Return whether the document defines `name`, wherever the definition is.
/// Always `false` while definitions are collected.
///
/// Every open node remembers the question, whatever the answer was, and is
/// parsed again when the answer changes. As with everything else that
/// `node` cannot see, a node opened afterwards must not depend on the answer
/// except through its kind, `state()` or `key`.
pub fn[T, K, S, N] SyntaxContext::is_defined(
  self : SyntaxContext[T, K, S, N],
  name : String,
) -> Bool {
  self.asked = self.asked.union(NameSet::of(name))
  self.defined_names.contains(name)
}

///|
/// Return whether this parse only collects definitions (see `Definitions`).
/// Its tree is dropped once the names are read, so the grammar can skip the
/// structure of any text that cannot contain a definition.
pub fn[T, K, S, N] SyntaxContext::collecting_definitions(
  self : SyntaxContext[T, K, S, N],
) -> Bool {
  self.collecting
}

///|
/// A small set of names, kept as one bit per name. Names can share a bit, so
/// two sets may seem to overlap when they do not, but never the other way
/// round. For reuse, that costs a node parsed again without need.
priv struct NameSet(UInt32)

///|
fn NameSet::empty() -> NameSet {
  NameSet(0U)
}

///|
/// The fixed seed makes the same nodes reusable in every run of a program.
fn NameSet::of(name : String) -> NameSet {
  NameSet(1U << (Hasher(seed=0)..combine_string(name).finalize() & 31))
}

///|
fn NameSet::union(self : NameSet, other : NameSet) -> NameSet {
  NameSet(self.0 | other.0)
}

///|
fn NameSet::is_disjoint(self : NameSet, other : NameSet) -> Bool {
  (self.0 & other.0) == 0U
}

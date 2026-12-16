///|
/// One element slot produced by `SyntaxNode::element_groups_by`: the
/// direct elements between two adjacent separator tokens, plus the slot's
/// source span recorded while the separators were still visible.
///
/// `start`/`end` cover the matched elements when the group is non-empty. For
/// an empty group they cover the slot itself: parent start to first separator
/// (leading), previous separator end to next separator start (doubled
/// separator), or previous separator end to parent end (trailing) — positions
/// raw element arrays cannot reconstruct after the walk discards the
/// separators.
struct ElementGroup {
  node_kind : RawKind
  index : Int32
  elements : Array[SyntaxElement]
  start : Int32
  end : Int32
}

///|
/// Build one group from the walk state: non-empty groups span their element
/// extent, empty groups span the slot between the surrounding boundaries.
fn ElementGroup::ElementGroup(
  node_kind : RawKind,
  index : Int32,
  elements : Array[SyntaxElement],
  slot_start : Int32,
  slot_end : Int32,
) -> ElementGroup {
  let (start, end) = if elements.length() == 0 {
    (slot_start, slot_end)
  } else {
    (elements[0].start(), elements[elements.length() - 1].end())
  }
  { node_kind, index, elements, start, end, }
}

///|
/// Zero-based position of this group among the N+1 slots of its parent walk.
pub fn ElementGroup::index(self : ElementGroup) -> Int32 {
  self.index
}

///|
/// Elements of this group in source order (never separator or trivia tokens),
/// as a read-only view: the wrapper's job is to keep `elements` consistent
/// with the slot span computed at construction, so the backing array is not
/// exposed for mutation.
pub fn ElementGroup::elements(self : ElementGroup) -> ArrayView[SyntaxElement] {
  self.elements[:]
}

///|
/// Absolute start of the group span (element extent, or slot span when empty).
pub fn ElementGroup::start(self : ElementGroup) -> Int32 {
  self.start
}

///|
/// Absolute end of the group span (element extent, or slot span when empty).
pub fn ElementGroup::end(self : ElementGroup) -> Int32 {
  self.end
}

///|
/// True when this slot holds no elements (leading, trailing, or doubled
/// separator).
pub fn ElementGroup::is_empty(self : ElementGroup) -> Bool {
  self.elements.length() == 0
}

///|
/// Split direct children into span-carrying element groups delimited by
/// `separator` tokens.
///
/// N separators always yield N+1 groups; empty groups are preserved
/// (leading, trailing, and doubled separators). Separator tokens themselves
/// appear in no group, and only *tokens* of the separator kind split — nodes
/// sharing the raw kind do not. When `trivia_kind` is provided, tokens of that
/// kind are excluded from groups (same convention as `nodes_and_tokens`). Each
/// group also records its slot span, computed during the separator walk so
/// that empty slots stay diagnosable.
pub fn[K : ToRawKind] SyntaxNode::element_groups_by(
  self : SyntaxNode,
  separator : K,
  trivia_kind~ : RawKind? = None,
) -> Array[ElementGroup] {
  let sep_raw = separator.to_raw()
  let node_kind = self.kind()
  let groups : Array[ElementGroup] = []
  let mut elements : Array[SyntaxElement] = []
  let mut slot_start = self.start()
  for elem in self.elements() {
    match elem {
      Token(sep) if sep.kind() == sep_raw => {
        groups.push(
          ElementGroup(
            node_kind,
            groups.length(),
            elements,
            slot_start,
            sep.start(),
          ),
        )
        elements = []
        slot_start = sep.end()
      }
      Token(t) if trivia_kind is Some(k) && t.kind() == k => ()
      _ => elements.push(elem)
    }
  }
  groups.push(
    ElementGroup(node_kind, groups.length(), elements, slot_start, self.end()),
  )
  groups
}

///|
/// Query tokens of `kind` within this group for cardinality validation.
pub fn[K : ToRawKind] ElementGroup::token_query(
  self : ElementGroup,
  kind : K,
) -> ElementQuery[SyntaxToken] {
  let target_kind = kind.to_raw()
  {
    node_kind: self.node_kind,
    scope_start: self.start,
    scope_end: self.end,
    target_kind,
    iter: self.elements
    .iter()
    .filter_map(elem => {
      match elem {
        SyntaxElement::Token(t) if t.kind() == target_kind => Some(t)
        _ => None
      }
    }),
  }
}

///|
/// Query child nodes of `kind` within this group for cardinality validation.
pub fn[K : ToRawKind] ElementGroup::child_query(
  self : ElementGroup,
  kind : K,
) -> ElementQuery[SyntaxNode] {
  let target_kind = kind.to_raw()
  {
    node_kind: self.node_kind,
    scope_start: self.start,
    scope_end: self.end,
    target_kind,
    iter: self.elements
    .iter()
    .filter_map(elem => {
      match elem {
        SyntaxElement::Node(n) if n.kind() == target_kind => Some(n)
        _ => None
      }
    }),
  }
}

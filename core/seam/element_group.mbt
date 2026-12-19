///|
/// One element slot produced by `SyntaxNode::split_by`: the
/// direct elements between two adjacent separator tokens, plus the slot's
/// source span recorded while the separators were still visible.
///
/// `start`/`end` cover the matched elements when the group is non-empty. For
/// an empty group they cover the slot itself: parent start to first separator
/// (leading), previous separator end to next separator start (doubled
/// separator), or previous separator end to parent end (trailing) — positions
/// raw element arrays cannot reconstruct after the walk discards the
/// separators.
#derive(Debug, Eq)
pub struct ElementGroup {
  priv node_kind : RawKind
  /// Zero-based position of this group among the N+1 slots of its parent walk.
  index : Int32
  /// Elements of this group in source order (never separator tokens; trivia tokens
  /// excluded unless `include_trivia=true`).
  elements : ReadOnlyArray[SyntaxElement]
  /// Absolute start of the group span (element extent, or slot span when empty).
  start : Int32
  /// Absolute end of the group span (element extent, or slot span when empty).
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
  {
    node_kind,
    index,
    elements: ReadOnlyArray::from_array(elements),
    start,
    end,
  }
}

///|
/// True when this slot holds no elements (leading, trailing, or doubled
/// separator).

///|
/// Number of elements in this group.
pub fn ElementGroup::length(self : ElementGroup) -> Int32 {
  self.elements.length()
}

///|
/// Return the element at `index` in this group.
#alias("_[_]")
pub fn ElementGroup::at(self : ElementGroup, index : Int32) -> SyntaxElement {
  self.elements[index]
}

///|
pub fn ElementGroup::is_empty(self : ElementGroup) -> Bool {
  self.elements.length() == 0
}

///|
/// Iterate over the elements in this group in source order.
/// Enables direct `for elem in group` iteration.
pub fn ElementGroup::iter(self : ElementGroup) -> Iter[SyntaxElement] {
  self.elements.iter()
}

///|
/// Split direct children into span-carrying element groups delimited by
/// `separator` tokens.
///
/// N separators always yield N+1 groups; empty groups are preserved
/// (leading, trailing, and doubled separators). Separator tokens themselves
/// appear in no group, and only *tokens* of the separator kind split — nodes
/// sharing the raw kind do not. Tokens classified as trivia by this node's
/// `SyntaxPolicy` are excluded unless `include_trivia=true`. Each group
/// also records its slot span, computed during the separator walk so that
/// empty slots stay diagnosable.
pub fn[K : ToRawKind] SyntaxNode::split_by(
  self : SyntaxNode,
  separator : K,
  include_trivia~ : Bool = false,
) -> Array[ElementGroup] {
  let separator_kind = separator.to_raw()
  let node_kind = self.kind()
  let policy = self.cst.policy
  let groups : Array[ElementGroup] = []
  let mut elements : Array[SyntaxElement] = []
  let mut slot_start = self.start()
  for element in self.elements() {
    match element {
      Token(separator_token) if separator_token.kind() == separator_kind => {
        groups.push(
          ElementGroup(
            node_kind,
            groups.length(),
            elements,
            slot_start,
            separator_token.start(),
          ),
        )
        elements = []
        slot_start = separator_token.end()
      }
      Token(token) if !include_trivia && policy.is_trivia(token.kind()) => ()
      _ => elements.push(element)
    }
  }
  groups.push(
    ElementGroup(node_kind, groups.length(), elements, slot_start, self.end()),
  )
  groups
}

///|
/// Query tokens of `kind` within this group for iteration or cardinality
/// validation.
pub fn[K : ToRawKind] ElementGroup::query_tokens(
  self : ElementGroup,
  kind : K,
) -> ElementQuery[SyntaxToken] {
  {
    scope: GroupScope(self),
    target_kind: kind.to_raw(),
    element: Token,
    open_iter: tokens_in_scope,
    span_of: token_span,
  }
}

///|
/// Query child nodes of `kind` within this group for iteration or cardinality
/// validation.
pub fn[K : ToRawKind] ElementGroup::query_children(
  self : ElementGroup,
  kind : K,
) -> ElementQuery[SyntaxNode] {
  {
    scope: GroupScope(self),
    target_kind: kind.to_raw(),
    element: Child,
    open_iter: children_in_scope,
    span_of: node_span,
  }
}

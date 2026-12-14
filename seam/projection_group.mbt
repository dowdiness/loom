///|
/// One element slot produced by `SyntaxNode::element_groups_by`: the
/// direct elements between two adjacent separator tokens, plus the slot's
/// source span recorded while the separators were still visible.
///
/// `start`/`end` cover the matched elements when the group is non-empty. For
/// an empty group they cover the slot itself: parent start to first separator
/// (leading), previous separator end to next separator start (doubled
/// separator), or previous separator end to parent end (trailing) — positions
/// the raw `Array[Array[SyntaxElement]]` groups cannot reconstruct after the
/// walk discards the separators.
pub struct ElementGroup {
  priv parent : SyntaxNode
  priv index : Int32
  priv elements : Array[SyntaxElement]
  priv start : Int32
  priv end : Int32
}

///|
/// Build one group from the walk state: non-empty groups span their element
/// extent, empty groups span the slot between the surrounding boundaries.
fn ElementGroup::ElementGroup(
  parent : SyntaxNode,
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
  { parent, index, elements, start, end, }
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
pub fn SyntaxNode::element_groups_by(
  self : SyntaxNode,
  separator : RawKind,
  trivia_kind~ : RawKind? = None,
) -> Array[ElementGroup] {
  // Builder state: a group closes at each separator token, whose span is the
  // only place the enclosing slot boundaries are visible.
  let groups : Array[ElementGroup] = []
  let mut elements : Array[SyntaxElement] = []
  let mut slot_start = self.start()
  for elem in self.elements() {
    match elem {
      Token(sep) if sep.kind() == separator => {
        groups.push(
          ElementGroup(self, groups.length(), elements, slot_start, sep.start()),
        )
        elements = []
        slot_start = sep.end()
      }
      Token(t) if trivia_kind is Some(k) && t.kind() == k => ()
      _ => elements.push(elem)
    }
  }
  groups.push(
    ElementGroup(self, groups.length(), elements, slot_start, self.end()),
  )
  groups
}

///|
/// Tokens of this group matching `kind`, in source order.
fn ElementGroup::tokens_of_kind(
  self : ElementGroup,
  kind : RawKind,
) -> Array[SyntaxToken] {
  self.elements
  .iter()
  .filter_map(elem => {
    match elem {
      SyntaxElement::Token(t) => if t.kind() == kind { Some(t) } else { None }
      SyntaxElement::Node(_) => None
    }
  })
  .collect()
}

///|
/// Child nodes of this group matching `kind`, in source order.
fn ElementGroup::children_of_kind(
  self : ElementGroup,
  kind : RawKind,
) -> Array[SyntaxNode] {
  self.elements
  .iter()
  .filter_map(elem => {
    match elem {
      SyntaxElement::Node(n) => if n.kind() == kind { Some(n) } else { None }
      SyntaxElement::Token(_) => None
    }
  })
  .collect()
}

///|
/// Shape error for a group-level token check: matched tokens when present,
/// the group span (slot span for an empty group) when none matched.
fn ElementGroup::token_error(
  self : ElementGroup,
  kind : RawKind,
  matches : Array[SyntaxToken],
  expectation : ProjectionShapeExpectation,
  message~ : String,
) -> ProjectionShapeError {
  let (start, end) = if matches.length() == 0 {
    (self.start, self.end)
  } else {
    (matches[0].start(), matches[matches.length() - 1].end())
  }
  ProjectionShapeError(
    self.parent,
    kind,
    TokenElement,
    expectation,
    matches.length(),
    start,
    end,
    message~,
  )
}

///|
/// Shape error for a group-level child check: matched children when present,
/// the group span (slot span for an empty group) when none matched.
fn ElementGroup::child_error(
  self : ElementGroup,
  kind : RawKind,
  matches : Array[SyntaxNode],
  expectation : ProjectionShapeExpectation,
  message~ : String,
) -> ProjectionShapeError {
  let (start, end) = if matches.length() == 0 {
    (self.start, self.end)
  } else {
    (matches[0].start(), matches[matches.length() - 1].end())
  }
  ProjectionShapeError(
    self.parent,
    kind,
    ChildElement,
    expectation,
    matches.length(),
    start,
    end,
    message~,
  )
}

///|
/// Require zero tokens of `kind` in this group.
///
/// Group-level analogue of `SyntaxNode::expect_no_tokens_of_kind`:
/// `node_kind` is the parent node's kind, and the group index belongs in the
/// projection-supplied `message` (e.g. "argument 2: unexpected count").
pub fn ElementGroup::expect_no_tokens_of_kind(
  self : ElementGroup,
  kind : RawKind,
  message~ : String,
) -> Result[Unit, ProjectionShapeError] {
  let matches = self.tokens_of_kind(kind)
  if matches.length() == 0 {
    Ok(())
  } else {
    Err(self.token_error(kind, matches, ExpectedZero, message~))
  }
}

///|
/// Accept zero or one token of `kind` in this group; reject two or more.
pub fn ElementGroup::optional_token_of_kind(
  self : ElementGroup,
  kind : RawKind,
  message~ : String,
) -> Result[SyntaxToken?, ProjectionShapeError] {
  let matches = self.tokens_of_kind(kind)
  match matches.length() {
    0 => Ok(None)
    1 => Ok(Some(matches[0]))
    _ => Err(self.token_error(kind, matches, ExpectedOptional, message~))
  }
}

///|
/// Require exactly one token of `kind` in this group. An empty group reports
/// its slot span, so a missing argument is underlined where it should appear.
pub fn ElementGroup::required_token_of_kind(
  self : ElementGroup,
  kind : RawKind,
  message~ : String,
) -> Result[SyntaxToken, ProjectionShapeError] {
  let matches = self.tokens_of_kind(kind)
  match matches.length() {
    1 => Ok(matches[0])
    _ => Err(self.token_error(kind, matches, ExpectedOne, message~))
  }
}

///|
/// Require zero child nodes of `kind` in this group.
pub fn ElementGroup::expect_no_children_of_kind(
  self : ElementGroup,
  kind : RawKind,
  message~ : String,
) -> Result[Unit, ProjectionShapeError] {
  let matches = self.children_of_kind(kind)
  if matches.length() == 0 {
    Ok(())
  } else {
    Err(self.child_error(kind, matches, ExpectedZero, message~))
  }
}

///|
/// Accept zero or one child node of `kind` in this group; reject two or more.
pub fn ElementGroup::optional_child_of_kind(
  self : ElementGroup,
  kind : RawKind,
  message~ : String,
) -> Result[SyntaxNode?, ProjectionShapeError] {
  let matches = self.children_of_kind(kind)
  match matches.length() {
    0 => Ok(None)
    1 => Ok(Some(matches[0]))
    _ => Err(self.child_error(kind, matches, ExpectedOptional, message~))
  }
}

///|
/// Require exactly one child node of `kind` in this group. An empty group
/// reports its slot span, so a missing argument is underlined where it should
/// appear.
pub fn ElementGroup::required_child_of_kind(
  self : ElementGroup,
  kind : RawKind,
  message~ : String,
) -> Result[SyntaxNode, ProjectionShapeError] {
  let matches = self.children_of_kind(kind)
  match matches.length() {
    1 => Ok(matches[0])
    _ => Err(self.child_error(kind, matches, ExpectedOne, message~))
  }
}

///|
/// Ephemeral positioned view over a `CstNode`.
///
/// A `SyntaxNode` pairs an immutable `CstNode` with the absolute UTF-16
/// code-unit `offset` of its start in the source. Unlike `CstNode`,
/// `SyntaxNode` values are created on demand and are not cached or shared.
///
/// **Invariant:** `offset + cst.text_len` is the exclusive end offset.
#derive(Debug(ignore=[SyntaxNode]))
struct SyntaxNode {
  cst : CstNode
  parent : SyntaxNode?
  offset : Int32
}

///|
/// Full constructor. `parent` is `None` for root nodes.
/// Internal use only — callers outside seam use `SyntaxNode::SyntaxNode`.
fn SyntaxNode::with_parent(
  cst : CstNode,
  parent : SyntaxNode?,
  offset : Int32,
) -> SyntaxNode {
  { cst, parent, offset, }
}

///|
/// Create a root SyntaxNode from a CstNode.
///
/// `offset` is the UTF-16 code-unit position of the CST within the source,
/// defaulting to 0. Use a non-zero offset when the CST originates from a
/// sub-range of a larger source (for example, embedding a partial parse result
/// at a known position). The created node has no parent.
pub fn SyntaxNode::SyntaxNode(cst : CstNode, offset~ : Int32 = 0) -> SyntaxNode {
  SyntaxNode::with_parent(cst, None, offset)
}

///|
/// The parent node, or None when this is the root.
pub fn SyntaxNode::parent(self : SyntaxNode) -> SyntaxNode? {
  self.parent
}

///|
/// Lazily iterate from this node up through each parent to the root.
pub fn SyntaxNode::ancestors(self : SyntaxNode) -> Iter[SyntaxNode] {
  let mut current : SyntaxNode? = Some(self)
  Iter(() => {
    match current {
      Some(node) => {
        current = node.parent
        Some(node)
      }
      None => None
    }
  })
}

///|
/// First interior-node child, or None if this is a leaf or has only token children.
/// Thin wrapper over nth_child(0).
pub fn SyntaxNode::first_child(self : SyntaxNode) -> SyntaxNode? {
  self.nth_child(0)
}

///|
/// First token anywhere in this subtree (depth-first, left-to-right).
/// Returns None when the subtree contains no tokens.
pub fn SyntaxNode::first_token(self : SyntaxNode) -> SyntaxToken? {
  fn scan(cst : CstNode, node_offset : Int32) -> SyntaxToken? {
    let mut pos = node_offset
    for elem in cst.children {
      match elem {
        CstElement::Token(t) => return Some(SyntaxToken(t, pos))
        CstElement::Node(child) => {
          match scan(child, pos) {
            Some(_) as found => return found
            None => ()
          }
          pos = pos + child.text_len
        }
      }
    }
    None
  }
  scan(self.cst, self.offset)
}

///|
/// Absolute UTF-16 code-unit offset of this node's start in the source.
pub fn SyntaxNode::start(self : SyntaxNode) -> Int32 {
  self.offset
}

///|
/// Exclusive UTF-16 code-unit offset of this node's end in the source (`start + text_len`).
pub fn SyntaxNode::end(self : SyntaxNode) -> Int32 {
  self.offset + self.cst.text_len
}

///|
/// The language-agnostic kind of the underlying `CstNode`.
pub fn SyntaxNode::kind(self : SyntaxNode) -> RawKind {
  self.cst.kind
}

///|
/// Covered source text of this node: the concatenation of every token's text
/// in this subtree, in source order (trivia included).
///
/// Reconstructed from the tokens themselves, so it never needs the original
/// source string and works for synthetic (non-source-backed) tokens too.
/// Allocates a fresh `String` per call; `text().length()` equals
/// `end() - start()`.
pub fn SyntaxNode::text(self : SyntaxNode) -> String {
  self.cst.text()
}

///|
/// Show: compact form — "SyntaxNode@[start,end)"
pub impl Show for SyntaxNode with fn output(self, logger) {
  logger.write_string("SyntaxNode@[")
  logger.write_string(self.start().to_string())
  logger.write_string(",")
  logger.write_string(self.end().to_string())
  logger.write_string(")")
}

///|
/// Direct interior child `SyntaxNode`s in source order (leaf tokens are skipped).
pub fn SyntaxNode::children(self : SyntaxNode) -> Iter[SyntaxNode] {
  let children = self.cst.children
  let mut i = 0
  let mut pos = self.offset
  Iter(() => {
    while i < children.length() {
      let elem = children[i]
      i = i + 1
      match elem {
        CstElement::Node(child) => {
          let node = SyntaxNode::with_parent(child, Some(self), pos)
          pos = pos + child.text_len
          return Some(node)
        }
        CstElement::Token(t) => pos = pos + t.text_len()
      }
    }
    None
  })
}

///|
/// All direct elements (interior nodes and leaf tokens) in source order,
/// with computed absolute offsets.
pub fn SyntaxNode::elements(self : SyntaxNode) -> Iter[SyntaxElement] {
  let children = self.cst.children
  let mut i = 0
  let mut pos = self.offset
  Iter(() => {
    if i >= children.length() {
      return None
    }
    let elem = children[i]
    i = i + 1
    match elem {
      CstElement::Node(child) => {
        let node = SyntaxElement::Node(
          SyntaxNode::with_parent(child, Some(self), pos),
        )
        pos = pos + child.text_len
        Some(node)
      }
      CstElement::Token(t) => {
        let token = SyntaxElement::Token(SyntaxToken(t, pos))
        pos = pos + t.text_len()
        Some(token)
      }
    }
  })
}

///|
/// Partition direct children into interior nodes and leaf tokens.
/// Tokens classified as trivia by this node's `SyntaxPolicy` are excluded
/// unless `include_trivia=true`. Both arrays preserve source order. Useful for
/// infix expressions where nodes are operands and tokens are operators.
pub fn SyntaxNode::nodes_and_tokens(
  self : SyntaxNode,
  include_trivia~ : Bool = false,
) -> (Array[SyntaxNode], Array[SyntaxToken]) {
  let policy = self.cst.policy
  let nodes : Array[SyntaxNode] = []
  let tokens : Array[SyntaxToken] = []
  for elem in self.elements() {
    match elem {
      Node(n) => nodes.push(n)
      Token(t) =>
        if include_trivia || !policy.is_trivia(t.kind()) {
          tokens.push(t)
        }
    }
  }
  (nodes, tokens)
}

///|
/// Direct leaf tokens in source order (child nodes are skipped).
pub fn SyntaxNode::direct_tokens(self : SyntaxNode) -> Iter[SyntaxToken] {
  let children = self.cst.children
  let mut i = 0
  let mut pos = self.offset
  Iter(() => {
    while i < children.length() {
      let elem = children[i]
      i = i + 1
      match elem {
        CstElement::Token(t) => {
          let token = SyntaxToken(t, pos)
          pos = pos + t.text_len()
          return Some(token)
        }
        CstElement::Node(child) => pos = pos + child.text_len
      }
    }
    None
  })
}

///|
/// Direct interior child nodes whose kind matches `kind`, in source order.
pub fn[K : ToRawKind] SyntaxNode::children_of(
  self : SyntaxNode,
  kind : K,
) -> Iter[SyntaxNode] {
  let target = kind.to_raw()
  let children = self.cst.children
  let mut i = 0
  let mut pos = self.offset
  Iter(() => {
    while i < children.length() {
      let elem = children[i]
      i = i + 1
      match elem {
        CstElement::Node(child) => {
          let start = pos
          pos = pos + child.text_len
          if child.kind == target {
            return Some(SyntaxNode::with_parent(child, Some(self), start))
          }
        }
        CstElement::Token(t) => pos = pos + t.text_len()
      }
    }
    None
  })
}

///|
/// First direct leaf token whose kind matches `kind`, with its absolute offset.
pub fn[K : ToRawKind] SyntaxNode::token(
  self : SyntaxNode,
  kind : K,
) -> SyntaxToken? {
  let target = kind.to_raw()
  let mut pos = self.offset
  for elem in self.cst.children {
    match elem {
      CstElement::Token(t) => {
        if t.kind == target {
          return Some(SyntaxToken(t, pos))
        }
        pos = pos + t.text_len()
      }
      CstElement::Node(child) => pos = pos + child.text_len
    }
  }
  None
}

///|
/// Direct leaf tokens whose kind matches `kind`, in source order.
pub fn[K : ToRawKind] SyntaxNode::tokens_of(
  self : SyntaxNode,
  kind : K,
) -> Iter[SyntaxToken] {
  let target = kind.to_raw()
  let children = self.cst.children
  let mut i = 0
  let mut pos = self.offset
  Iter(() => {
    while i < children.length() {
      let elem = children[i]
      i = i + 1
      match elem {
        CstElement::Token(t) => {
          let start = pos
          pos = pos + t.text_len()
          if t.kind == target {
            return Some(SyntaxToken(t, start))
          }
        }
        CstElement::Node(child) => pos = pos + child.text_len
      }
    }
    None
  })
}

///|
/// Tight UTF-16 code-unit span of this node, skipping leading and trailing
/// trivia tokens as classified by this node's `SyntaxPolicy`.
///
/// Interior `CstNode` children are never treated as trivia.
pub fn SyntaxNode::tight_span(self : SyntaxNode) -> (Int32, Int32) {
  let policy = self.cst.policy
  self
  .elements()
  .filter(elem => {
    match elem {
      Token(t) => !policy.is_trivia(t.kind())
      Node(_) => true
    }
  })
  .fold(init=(None : (Int32, Int32)?), (span, elem) => {
    match span {
      None => Some((elem.start(), elem.end()))
      Some((start, _)) => Some((start, elem.end()))
    }
  })
  .unwrap_or((self.offset, self.offset))
}

///|
/// Returns the underlying `CstNode`.
///
/// **Advanced use only.** Use this when you need to pass the raw
/// `CstNode` to infrastructure that requires it (e.g. reuse cursors).
/// Prefer the SyntaxNode API for all navigation and position queries.
pub fn SyntaxNode::cst_node(self : SyntaxNode) -> CstNode {
  self.cst
}

///|
/// Positioned equality: two `SyntaxNode`s are equal iff they share the same
/// absolute `offset` and structurally equal underlying `CstNode`s. `parent` is
/// excluded so equality matches `Hash` and depends only on the node's own
/// positioned identity.
pub impl Eq for SyntaxNode with fn equal(self, other : SyntaxNode) -> Bool {
  self.offset == other.offset && self.cst == other.cst
}

///|
pub impl Hash for SyntaxNode with fn hash_combine(self, hasher) {
  hasher.combine_int(self.offset)
  hasher.combine_int(self.cst.hash)
}

///|
/// Generic JSON serialization of a SyntaxNode.
/// Produces: { "kind": <raw int>, "start": <int>, "end": <int>, "children": [...] }
/// Tokens appear as: { "kind": <raw int>, "text": <string>, "start": <int>, "end": <int> }
/// For typed semantic JSON, use the view types in your language package instead.
pub impl ToJson for SyntaxNode with fn to_json(self) -> Json {
  let RawKind(node_kind) = self.cst.kind
  let children_json : Array[Json] = self
    .elements()
    .map(elem => {
      match elem {
        Node(n) => ToJson::to_json(n)
        Token(t) => {
          let RawKind(token_kind) = t.kind()
          (
            {
              "kind": (token_kind : Int32),
              "text": t.text(),
              "start": (t.start() : Int32),
              "end": (t.end() : Int32),
            } : Json)
        }
      }
    })
    .collect()
  {
    "kind": (node_kind : Int32),
    "start": (self.offset : Int32),
    "end": (self.end() : Int32),
    "children": children_json,
  }
}

///|
/// Return the nth interior-node child (0-indexed, skipping token children).
/// Returns None if there are fewer than n+1 interior children.
pub fn SyntaxNode::nth_child(self : SyntaxNode, n : Int32) -> SyntaxNode? {
  guard n >= 0 else { None }
  let mut i = 0
  let mut pos = self.offset
  for elem in self.cst.children {
    match elem {
      CstElement::Node(child) => {
        if i == n {
          return Some(SyntaxNode::with_parent(child, Some(self), pos))
        }
        i = i + 1
        pos = pos + child.text_len
      }
      CstElement::Token(t) => pos = pos + t.text_len()
    }
  }
  None
}

///|
/// First direct interior child node whose kind matches `kind`, or None.
pub fn[K : ToRawKind] SyntaxNode::child(
  self : SyntaxNode,
  kind : K,
) -> SyntaxNode? {
  let target = kind.to_raw()
  let mut pos = self.offset
  for elem in self.cst.children {
    match elem {
      CstElement::Node(child) => {
        if child.kind == target {
          return Some(SyntaxNode::with_parent(child, Some(self), pos))
        }
        pos = pos + child.text_len
      }
      CstElement::Token(t) => pos = pos + t.text_len()
    }
  }
  None
}

///|
/// Deepest descendant node whose `[start, end)` span contains `offset`.
///
/// Returns `None` when `offset` is outside `[self.start(), self.end())`
/// (including empty nodes where `start == end`).
pub fn SyntaxNode::node_at(self : SyntaxNode, offset : Int32) -> SyntaxNode? {
  if offset < self.start() || offset >= self.end() {
    return None
  }
  for cur = self {
    match cur.cst.child_at(offset - cur.offset) {
      Some({ element: Node(child), offset: child_offset, .. }) =>
        continue SyntaxNode::with_parent(
            child,
            Some(cur),
            cur.offset + child_offset,
          )
      _ => break Some(cur)
    }
  }
}

///|
/// True when this node's kind is classified as an error or incomplete signal
/// by its `SyntaxPolicy`.
/// Does not traverse children — use `contains_error()` for O(1) cached subtree checking.
pub fn SyntaxNode::is_error(self : SyntaxNode) -> Bool {
  self.cst.policy.is_error_or_incomplete(self.cst.kind)
}

///|
/// O(1) cached check: true when this node or any descendant carries an error
/// or incomplete kind under the tree's `SyntaxPolicy`.
pub fn SyntaxNode::contains_error(self : SyntaxNode) -> Bool {
  self.cst.contains_error()
}

///|
/// True when the optional half-open range `[start, end)` is empty (`start >= end`).
fn is_empty_range(start : Int32?, end : Int32?) -> Bool {
  match (start, end) {
    (Some(s), Some(e)) => s >= e
    _ => false
  }
}

///|
/// Half-open UTF-16 intersection test for `[elem_start, elem_end)` against
/// optional bounds `[start, end)` (assuming `!is_empty_range(start, end)`).
///
/// - Non-empty elements (`elem_start < elem_end`) intersect when
///   `elem_end > start` (if given) and `elem_start < end` (if given).
/// - Zero-length elements (`elem_start == elem_end == p`) intersect when
///   `start <= p` (if given) and `p < end` (if given).
fn span_intersects_range(
  elem_start : Int32,
  elem_end : Int32,
  start : Int32?,
  end : Int32?,
) -> Bool {
  let after_start = match start {
    None => true
    Some(s) =>
      if elem_start == elem_end {
        s <= elem_start
      } else {
        elem_end > s
      }
  }
  let before_end = match end {
    None => true
    Some(e) => elem_start < e
  }
  after_start && before_end
}

///|
/// True when `cst` ends with a zero-length child node or token at its right edge.
/// Runs in O(1) for the common case where the last child is non-empty, and at
/// most O(depth) along the rightmost spine.
fn has_trailing_zero_width(cst : CstNode) -> Bool {
  let mut cur = cst
  for ;; {
    let len = cur.children.length()
    if len == 0 {
      return false
    }
    match cur.children[len - 1] {
      CstElement::Token(t) => return t.text_len() == 0
      CstElement::Node(child) => {
        if child.text_len == 0 {
          return true
        }
        cur = child
      }
    }
  }
}

///|
/// True when `cst` at `node_offset` intersects `[start, end)`, including when
/// `node_end == start` and `cst` carries a trailing zero-length descendant at
/// `start` (which satisfies `start <= p < end`).
fn node_intersects_range(
  cst : CstNode,
  node_offset : Int32,
  start : Int32?,
  end : Int32?,
) -> Bool {
  let node_end = node_offset + cst.text_len
  if span_intersects_range(node_offset, node_end, start, end) {
    return true
  }
  match start {
    Some(s) if node_end == s &&
      span_intersects_range(node_end, node_end, start, end) =>
      has_trailing_zero_width(cst)
    _ => false
  }
}

///|
#valtype
priv struct CursorFrame {
  children : Array[CstElement]
  index : Int32
  offset : Int32
}

///|
fn first_child_in_range(
  cst : CstNode,
  node_offset : Int32,
  start : Int32?,
) -> (Int32, Int32)? {
  match start {
    None => if cst.children.is_empty() { None } else { Some((0, node_offset)) }
    Some(s) => {
      let local_start = if s <= node_offset { 0 } else { s - node_offset }
      match cst.child_reaching(local_start) {
        Some((index, rel_offset)) => Some((index, node_offset + rel_offset))
        None => None
      }
    }
  }
}

///|
fn push_cursor_frame(
  stack : Array[CursorFrame],
  cst : CstNode,
  node_offset : Int32,
  start : Int32?,
) -> Unit {
  match first_child_in_range(cst, node_offset, start) {
    Some((index, offset)) =>
      stack.push({ children: cst.children, index, offset, })
    None => ()
  }
}

///|
/// Lazy iterator over all tokens in this subtree in source order (trivia
/// included), optionally pruned to the half-open UTF-16 range `[start, end)`.
///
/// Uses an explicit `#valtype` cursor stack (`O(depth)` space) and `O(log B)`
/// per-level subtree pruning via `CstNode::child_reaching` when `start` is
/// provided.
///
/// - Omitting `start` or `end` leaves that side unbounded; omitting both walks
///   the entire subtree.
/// - Empty or inverted ranges (`start >= end`) yield no tokens.
/// - Non-empty tokens intersect when `token.end() > start` and
///   `token.start() < end` (boundary-touching tokens are excluded).
/// - Zero-length tokens (`start == end == p`) intersect when `start <= p < end`.
///   For point/boundary queries at a cursor offset, use `SyntaxNode::token_at`.
pub fn SyntaxNode::tokens(
  self : SyntaxNode,
  start? : Int32,
  end? : Int32,
) -> Iter[SyntaxToken] {
  guard !is_empty_range(start, end) &&
    node_intersects_range(self.cst, self.offset, start, end) else {
    return Iter::empty()
  }
  let stack : Array[CursorFrame] = []
  push_cursor_frame(stack, self.cst, self.offset, start)
  Iter(() => {
    for ;; {
      let top_idx = stack.length() - 1
      if top_idx < 0 {
        return None
      }
      let frame = stack[top_idx]
      let past_end = match end {
        Some(e) => frame.offset >= e
        None => false
      }
      if frame.index >= frame.children.length() || past_end {
        ignore(stack.pop())
        continue
      }
      let elem = frame.children[frame.index]
      let elem_start = frame.offset
      let elem_end = elem_start + elem.text_len()
      stack[top_idx] = { ..frame, index: frame.index + 1, offset: elem_end, }
      match elem {
        CstElement::Token(t) =>
          if span_intersects_range(elem_start, elem_end, start, end) {
            return Some(SyntaxToken(t, elem_start))
          }
        CstElement::Node(child) =>
          if node_intersects_range(child, elem_start, start, end) {
            push_cursor_frame(stack, child, elem_start, start)
          }
      }
    }
  })
}

///|
/// Find the token(s) at a UTF-16 code-unit offset.
///
/// Returns `Single` when `offset` falls strictly inside a token's span.
/// Also returns `Single` when `offset` exactly hits a zero-width token
/// (`start == end == offset`), commonly used by parser error recovery.
/// Returns `Between` when `offset` sits exactly on the boundary between two
/// adjacent tokens (`left.end() == offset == right.start()`).
/// Returns `None` when no token covers the offset.
///
/// Uses `CstNode::child_reaching` to prune subtrees outside
/// `offset` in O(log B) per level with zero intermediate `SyntaxNode`
/// allocations, returning in O(1) for out-of-range offsets.
pub fn SyntaxNode::token_at(self : SyntaxNode, offset : Int32) -> TokenAtOffset {
  if offset < self.offset || offset > self.offset + self.cst.text_len {
    return TokenAtOffset::None
  }
  let mut left : SyntaxToken? = None
  let mut right : SyntaxToken? = None
  let mut found : TokenAtOffset? = None
  fn scan(cst : CstNode, node_offset : Int32) -> Unit {
    if found is Some(_) {
      return
    }
    let local_offset = offset - node_offset
    let (start_index, start_offset) = match cst.child_reaching(local_offset) {
      Some(pair) => pair
      None => return
    }
    let mut pos = node_offset + start_offset
    let children = cst.children
    for i = start_index; i < children.length(); i = i + 1 {
      if found is Some(_) || pos > offset {
        break
      }
      match children[i] {
        CstElement::Token(t) => {
          let end = pos + t.text_len()
          if pos == offset && end == offset {
            found = Some(Single(SyntaxToken(t, pos)))
            break
          }
          if pos < offset && offset < end {
            found = Some(Single(SyntaxToken(t, pos)))
            break
          }
          if end == offset {
            left = Some(SyntaxToken(t, pos))
          }
          if pos == offset {
            right = Some(SyntaxToken(t, pos))
          }
          pos = end
        }
        CstElement::Node(child) => {
          scan(child, pos)
          pos = pos + child.text_len
        }
      }
    }
  }
  scan(self.cst, self.offset)
  match found {
    Some(r) => r
    None =>
      match (left, right) {
        (Some(l), Some(r)) => Between(l, r)
        (Some(l), None) => Single(l) // cursor at end of last token
        (None, Some(r)) => Single(r) // cursor at start of first token
        _ => TokenAtOffset::None
      }
  }
}

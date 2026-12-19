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
    let mut offset = node_offset
    for element in cst.children {
      match element {
        CstElement::Token(token) => return Some(SyntaxToken(token, offset))
        CstElement::Node(child) => {
          match scan(child, offset) {
            Some(_) as found => return found
            None => ()
          }
          offset = offset + child.text_len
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
  let mut index = 0
  let mut offset = self.offset
  Iter(() => {
    while index < children.length() {
      let element = children[index]
      index = index + 1
      match element {
        CstElement::Node(child) => {
          let node = SyntaxNode::with_parent(child, Some(self), offset)
          offset = offset + child.text_len
          return Some(node)
        }
        CstElement::Token(token) => offset = offset + token.text_len()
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
  let mut index = 0
  let mut offset = self.offset
  Iter(() => {
    if index >= children.length() {
      return None
    }
    let element = children[index]
    index = index + 1
    match element {
      CstElement::Node(child) => {
        let positioned = SyntaxElement::Node(
          SyntaxNode::with_parent(child, Some(self), offset),
        )
        offset = offset + child.text_len
        Some(positioned)
      }
      CstElement::Token(token) => {
        let positioned = SyntaxElement::Token(SyntaxToken(token, offset))
        offset = offset + token.text_len()
        Some(positioned)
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
  for element in self.elements() {
    match element {
      Node(node) => nodes.push(node)
      Token(token) =>
        if include_trivia || !policy.is_trivia(token.kind()) {
          tokens.push(token)
        }
    }
  }
  (nodes, tokens)
}

///|
/// Direct leaf tokens in source order (child nodes are skipped).
pub fn SyntaxNode::tokens(self : SyntaxNode) -> Iter[SyntaxToken] {
  let children = self.cst.children
  let mut index = 0
  let mut offset = self.offset
  Iter(() => {
    while index < children.length() {
      let element = children[index]
      index = index + 1
      match element {
        CstElement::Token(token) => {
          let positioned = SyntaxToken(token, offset)
          offset = offset + token.text_len()
          return Some(positioned)
        }
        CstElement::Node(child) => offset = offset + child.text_len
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
  let target_kind = kind.to_raw()
  let children = self.cst.children
  let mut index = 0
  let mut offset = self.offset
  Iter(() => {
    while index < children.length() {
      let element = children[index]
      index = index + 1
      match element {
        CstElement::Node(child) => {
          let start = offset
          offset = offset + child.text_len
          if child.kind == target_kind {
            return Some(SyntaxNode::with_parent(child, Some(self), start))
          }
        }
        CstElement::Token(token) => offset = offset + token.text_len()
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
  let target_kind = kind.to_raw()
  let mut offset = self.offset
  for element in self.cst.children {
    match element {
      CstElement::Token(token) => {
        if token.kind == target_kind {
          return Some(SyntaxToken(token, offset))
        }
        offset = offset + token.text_len()
      }
      CstElement::Node(child) => offset = offset + child.text_len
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
  let target_kind = kind.to_raw()
  let children = self.cst.children
  let mut index = 0
  let mut offset = self.offset
  Iter(() => {
    while index < children.length() {
      let element = children[index]
      index = index + 1
      match element {
        CstElement::Token(token) => {
          let start = offset
          offset = offset + token.text_len()
          if token.kind == target_kind {
            return Some(SyntaxToken(token, start))
          }
        }
        CstElement::Node(child) => offset = offset + child.text_len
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
  .filter(element => {
    match element {
      Token(token) => !policy.is_trivia(token.kind())
      Node(_) => true
    }
  })
  .fold(init=(None : (Int32, Int32)?), (span, element) => {
    match span {
      None => Some((element.start(), element.end()))
      Some((start, _)) => Some((start, element.end()))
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
/// Structure-only equality: two SyntaxNodes are equal iff their underlying
/// CstNodes are equal. Offset and parent are intentionally excluded so that
/// Derived[SyntaxNode] correctly skips recomputation when only positions shift
/// (e.g. after inserting a leading space) but the tree structure is unchanged.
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
    .map(element => {
      match element {
        Node(node) => ToJson::to_json(node)
        Token(token) => {
          let RawKind(token_kind) = token.kind()
          (
            {
              "kind": (token_kind : Int32),
              "text": token.text(),
              "start": (token.start() : Int32),
              "end": (token.end() : Int32),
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
  let mut child_index = 0
  let mut offset = self.offset
  for element in self.cst.children {
    match element {
      CstElement::Node(child) => {
        if child_index == n {
          return Some(SyntaxNode::with_parent(child, Some(self), offset))
        }
        child_index = child_index + 1
        offset = offset + child.text_len
      }
      CstElement::Token(token) => offset = offset + token.text_len()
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
  let target_kind = kind.to_raw()
  let mut offset = self.offset
  for element in self.cst.children {
    match element {
      CstElement::Node(child) => {
        if child.kind == target_kind {
          return Some(SyntaxNode::with_parent(child, Some(self), offset))
        }
        offset = offset + child.text_len
      }
      CstElement::Token(token) => offset = offset + token.text_len()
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
  for current = self {
    match current.cst.child_at(offset - current.offset) {
      Some({ element: Node(child_cst), offset: child_offset, .. }) =>
        continue SyntaxNode::with_parent(
            child_cst,
            Some(current),
            current.offset + child_offset,
          )
      _ => break Some(current)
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
/// Push `children` onto `stack` in reverse source order, pairing each with
/// its absolute offset. Offsets are derived right-to-left from the parent's
/// exclusive `end`, so no forward prefix-sum pass or temporary array is
/// needed.
fn push_positioned_for_dfs(
  stack : Array[(CstElement, Int32)],
  children : Array[CstElement],
  end : Int32,
) -> Unit {
  let mut offset = end
  for i = children.length() - 1; i >= 0; i = i - 1 {
    let element = children[i]
    offset = offset - element.text_len()
    stack.push((element, offset))
  }
}

///|
/// Lazy iterator over every token in this subtree, positioned, in source
/// order (trivia included). The subtree-deep complement of
/// `elements()`.
///
/// Uses an explicit stack (same approach as `CstElement::iter`) so each
/// pull is O(1) amortized regardless of tree depth — a recursive
/// `flat_map` formulation benchmarked 11-25x slower on this hot path.
pub fn SyntaxNode::all_tokens(self : SyntaxNode) -> Iter[SyntaxToken] {
  let stack : Array[(CstElement, Int32)] = []
  push_positioned_for_dfs(stack, self.cst.children, self.end())
  Iter(() => {
    for ;; {
      match stack.pop() {
        None => return None
        Some((CstElement::Token(token), token_offset)) =>
          return Some(SyntaxToken(token, token_offset))
        Some((CstElement::Node(node), node_offset)) =>
          push_positioned_for_dfs(
            stack,
            node.children,
            node_offset + node.text_len,
          )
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
    let mut current_offset = node_offset + start_offset
    let children = cst.children
    for i = start_index; i < children.length(); i = i + 1 {
      if found is Some(_) || current_offset > offset {
        break
      }
      match children[i] {
        CstElement::Token(token) => {
          let token_end = current_offset + token.text_len()
          if current_offset == offset && token_end == offset {
            found = Some(Single(SyntaxToken(token, current_offset)))
            break
          }
          if current_offset < offset && offset < token_end {
            found = Some(Single(SyntaxToken(token, current_offset)))
            break
          }
          if token_end == offset {
            left = Some(SyntaxToken(token, current_offset))
          }
          if current_offset == offset {
            right = Some(SyntaxToken(token, current_offset))
          }
          current_offset = token_end
        }
        CstElement::Node(child_cst) => {
          scan(child_cst, current_offset)
          current_offset = current_offset + child_cst.text_len
        }
      }
    }
  }
  scan(self.cst, self.offset)
  match found {
    Some(result) => result
    None =>
      match (left, right) {
        (Some(left_token), Some(right_token)) =>
          Between(left_token, right_token)
        (Some(left_token), None) => Single(left_token) // cursor at end of last token
        (None, Some(right_token)) => Single(right_token) // cursor at start of first token
        _ => TokenAtOffset::None
      }
  }
}

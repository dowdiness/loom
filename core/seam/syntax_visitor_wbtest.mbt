///|
struct RecordingSyntaxVisitor {
  log : Array[String]
  skip_kind : RawKind?
  stop_kind : RawKind?
}

///|
fn syntax_visitor_kind_text(kind : RawKind) -> String {
  kind.0.to_string()
}

///|
fn syntax_visitor_span_text(start : Int32, end : Int32) -> String {
  "@" + start.to_string() + "-" + end.to_string()
}

///|
impl SyntaxVisitor for RecordingSyntaxVisitor with fn enter_node(self, node) {
  self.log.push(
    "enter:" +
    syntax_visitor_kind_text(node.kind()) +
    syntax_visitor_span_text(node.start(), node.end()),
  )
  match self.stop_kind {
    Some(kind) if node.kind() == kind => return WalkControl::Stop
    _ => ()
  }
  match self.skip_kind {
    Some(kind) if node.kind() == kind => WalkControl::SkipChildren
    _ => WalkControl::Continue
  }
}

///|
impl SyntaxVisitor for RecordingSyntaxVisitor with fn exit_node(self, node) {
  self.log.push(
    "exit:" +
    syntax_visitor_kind_text(node.kind()) +
    syntax_visitor_span_text(node.start(), node.end()),
  )
}

///|
impl SyntaxVisitor for RecordingSyntaxVisitor with fn visit_token(self, token) {
  self.log.push(
    "token:" +
    syntax_visitor_kind_text(token.kind()) +
    syntax_visitor_span_text(token.start(), token.end()) +
    ":" +
    token.text().to_owned(),
  )
  match self.stop_kind {
    Some(kind) if token.kind() == kind => WalkControl::Stop
    _ => WalkControl::Continue
  }
}

///|
fn syntax_visitor_token(kind : Int32, text : String) -> CstElement {
  Token(CstToken(RawKind(kind), text))
}

///|
fn syntax_visitor_node(
  kind : Int32,
  children : Array[CstElement],
) -> CstElement raise SyntaxPolicyError {
  Node(CstNode(RawKind(kind), children))
}

///|
test "SyntaxNode::walk walks source order" {
  let root = CstNode(RawKind(0), [
    syntax_visitor_token(1, "a"),
    syntax_visitor_node(2, [syntax_visitor_token(3, "b")]),
    syntax_visitor_token(4, "c"),
    syntax_visitor_node(5, [syntax_visitor_token(6, "d")]),
    syntax_visitor_token(7, "e"),
  ])
  let visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: None,
    stop_kind: None,
  }

  SyntaxNode(root).walk(visitor)

  inspect(
    visitor.log.join("|"),
    content="enter:0@0-5|token:1@0-1:a|enter:2@1-2|token:3@1-2:b|exit:2@1-2|token:4@2-3:c|enter:5@3-4|token:6@3-4:d|exit:5@3-4|token:7@4-5:e|exit:0@0-5",
  )
}

///|
test "SyntaxNode::walk handles SkipChildren and Stop directives" {
  let root = CstNode(RawKind(0), [
    syntax_visitor_node(9, [syntax_visitor_token(1, "x")]),
    syntax_visitor_token(2, "y"),
    syntax_visitor_node(8, [syntax_visitor_token(3, "z")]),
    syntax_visitor_token(4, "w"),
  ])

  let skip_visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: Some(RawKind(9)),
    stop_kind: None,
  }
  SyntaxNode(root).walk(skip_visitor)
  inspect(
    skip_visitor.log.join("|"),
    content="enter:0@0-4|enter:9@0-1|token:2@1-2:y|enter:8@2-3|token:3@2-3:z|exit:8@2-3|token:4@3-4:w|exit:0@0-4",
  )

  let stop_visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: None,
    stop_kind: Some(RawKind(8)),
  }
  SyntaxNode(root).walk(stop_visitor)
  inspect(
    stop_visitor.log.join("|"),
    content="enter:0@0-4|enter:9@0-1|token:1@0-1:x|exit:9@0-1|token:2@1-2:y|enter:8@2-3",
  )
}

///|
priv struct TokenOnlyVisitor {
  tokens : Array[String]
}

///|
impl SyntaxVisitor for TokenOnlyVisitor with fn visit_token(self, token) {
  self.tokens.push(token.text().to_owned())
  WalkControl::Continue
}

///|
test "SyntaxVisitor default hooks allow implementing only visit_token" {
  let root = CstNode(RawKind(0), [
    syntax_visitor_token(1, "a"),
    syntax_visitor_node(2, [syntax_visitor_token(3, "b")]),
    syntax_visitor_token(4, "c"),
  ])
  let visitor = TokenOnlyVisitor::{ tokens: [], }
  SyntaxNode(root).walk(visitor)
  inspect(visitor.tokens.join(","), content="a,b,c")
}

///|
test "SyntaxNode::walk with range bounds prunes out-of-range subtrees" {
  // a@[0,1), node2(b@[1,2)), c@[2,3), node5(d@[3,4)), e@[4,5)
  let root = CstNode(RawKind(0), [
    syntax_visitor_token(1, "a"),
    syntax_visitor_node(2, [syntax_visitor_token(3, "b")]),
    syntax_visitor_token(4, "c"),
    syntax_visitor_node(5, [syntax_visitor_token(6, "d")]),
    syntax_visitor_token(7, "e"),
  ])
  let visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: None,
    stop_kind: None,
  }
  SyntaxNode(root).walk(visitor, start=1, end=3)
  inspect(
    visitor.log.join("|"),
    content="enter:0@0-5|enter:2@1-2|token:3@1-2:b|exit:2@1-2|token:4@2-3:c|exit:0@0-5",
  )

  // Half-unbounded start=3
  let tail_visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: None,
    stop_kind: None,
  }
  SyntaxNode(root).walk(tail_visitor, start=3)
  inspect(
    tail_visitor.log.join("|"),
    content="enter:0@0-5|enter:5@3-4|token:6@3-4:d|exit:5@3-4|token:7@4-5:e|exit:0@0-5",
  )

  // Empty & inverted ranges invoke zero callbacks
  let empty_visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: None,
    stop_kind: None,
  }
  SyntaxNode(root).walk(empty_visitor, start=2, end=2)
  SyntaxNode(root).walk(empty_visitor, start=4, end=1)
  SyntaxNode(root).walk(empty_visitor, start=5, end=10)
  assert_eq(empty_visitor.log.length(), 0)
}

///|
test "SyntaxNode::walk range respects SkipChildren, zero-length, wide nodes, and parents" {
  let children : Array[CstElement] = [
    for i in 0..<12 => {
      syntax_visitor_node(10 + i, [syntax_visitor_token(100 + i, "xx")])
    }
  ]
  let root = SyntaxNode(CstNode(RawKind(0), children), offset=50)
  let visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: Some(RawKind(13)),
    stop_kind: None,
  }
  root.walk(visitor, start=56, end=60)
  inspect(
    visitor.log.join("|"),
    content="enter:0@50-74|enter:13@56-58|enter:14@58-60|token:104@58-60:xx|exit:14@58-60|exit:0@50-74",
  )

  // Zero-length node at start boundary is included; at end boundary is excluded
  let zw = SyntaxNode(
    CstNode(RawKind(0), [
      syntax_visitor_node(20, [syntax_visitor_token(21, "")]),
      syntax_visitor_token(22, "ab"),
      syntax_visitor_node(23, [syntax_visitor_token(24, "")]),
    ]),
  )
  let zw_visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: None,
    stop_kind: None,
  }
  zw.walk(zw_visitor, start=0, end=2)
  inspect(
    zw_visitor.log.join("|"),
    content="enter:0@0-2|enter:20@0-0|token:21@0-0:|exit:20@0-0|token:22@0-2:ab|exit:0@0-2",
  )
}

///|
priv struct ParentCheckVisitor {
  mut checked_children : Int32
  mut all_parents_match_root : Bool
  root : SyntaxNode
}

///|
impl SyntaxVisitor for ParentCheckVisitor with fn enter_node(self, node) {
  if node != self.root {
    self.checked_children = self.checked_children + 1
    if node.parent() != Some(self.root) {
      self.all_parents_match_root = false
    }
  }
  WalkControl::Continue
}

///|
test "SyntaxNode::walk with range preserves parent pointers on visited children" {
  let root = SyntaxNode(
    CstNode(RawKind(0), [
      syntax_visitor_node(1, [syntax_visitor_token(10, "aa")]),
      syntax_visitor_node(2, [syntax_visitor_token(11, "bb")]),
      syntax_visitor_node(3, [syntax_visitor_token(12, "cc")]),
    ]),
    offset=10,
  )
  let visitor = ParentCheckVisitor::{
    checked_children: 0,
    all_parents_match_root: true,
    root,
  }
  root.walk(visitor, start=12, end=14)
  assert_eq(visitor.checked_children, 1)
  assert_eq(visitor.all_parents_match_root, true)
}

///|
test "SyntaxNode::walk stops immediately when visit_token returns Stop" {
  let root = CstNode(RawKind(0), [
    syntax_visitor_token(1, "a"),
    syntax_visitor_node(2, [syntax_visitor_token(3, "b")]),
    syntax_visitor_token(4, "c"),
  ])
  let visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: None,
    stop_kind: Some(RawKind(3)),
  }
  SyntaxNode(root).walk(visitor)
  inspect(
    visitor.log.join("|"),
    content="enter:0@0-3|token:1@0-1:a|enter:2@1-2|token:3@1-2:b",
  )
}

///|
test "SyntaxNode::walk does not visit out-of-range node hosting trailing zero-width token" {
  // Root [0,2) -> Left [0,1) { "a" [0,1), "" [1,1) }, Right [1,2) { "b" [1,2) }
  let root = SyntaxNode(
    CstNode(RawKind(0), [
      syntax_visitor_node(1, [
        syntax_visitor_token(10, "a"),
        syntax_visitor_token(11, ""),
      ]),
      syntax_visitor_node(2, [syntax_visitor_token(12, "b")]),
    ]),
  )

  let visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: None,
    stop_kind: None,
  }
  root.walk(visitor, start=1, end=2)
  inspect(
    visitor.log.join("|"),
    content="enter:0@0-2|token:11@1-1:|enter:2@1-2|token:12@1-2:b|exit:2@1-2|exit:0@0-2",
  )

  // A Stop directive keyed on Left (kind 1) must never fire because Left is out of range.
  let stop_on_left = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: None,
    stop_kind: Some(RawKind(1)),
  }
  root.walk(stop_on_left, start=1, end=2)
  inspect(
    stop_on_left.log.join("|"),
    content="enter:0@0-2|token:11@1-1:|enter:2@1-2|token:12@1-2:b|exit:2@1-2|exit:0@0-2",
  )
}

///|
test "SyntaxNode::tokens and walk handle deep trailing zero-width spine" {
  let mut left = CstNode(RawKind(1), [syntax_visitor_token(11, "")])
  for _ in 0..<512 {
    left = CstNode(RawKind(1), [
      syntax_visitor_token(10, "a"),
      CstElement::Node(left),
    ])
  }
  let right = CstNode(RawKind(2), [syntax_visitor_token(12, "b")])
  let root = SyntaxNode(
    CstNode(RawKind(0), [CstElement::Node(left), CstElement::Node(right)]),
  )
  let via_tokens = root
    .tokens(start=512, end=513)
    .map(t => t.kind().0)
    .collect()
  assert_eq(via_tokens, [11, 12])

  let visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: None,
    stop_kind: None,
  }
  root.walk(visitor, start=512, end=513)
  inspect(
    visitor.log.join("|"),
    content="enter:0@0-513|enter:1@512-512|token:11@512-512:|exit:1@512-512|enter:2@512-513|token:12@512-513:b|exit:2@512-513|exit:0@0-513",
  )
}

///|
test "SyntaxNode::walk does not stack overflow on deep out-of-range left subtree" {
  let mut left = CstNode(RawKind(1), [syntax_visitor_token(10, "a")])
  for _ in 0..<10000 {
    left = CstNode(RawKind(1), [CstElement::Node(left)])
  }
  let right = CstNode(RawKind(2), [syntax_visitor_token(12, "b")])
  let root = SyntaxNode(
    CstNode(RawKind(0), [CstElement::Node(left), CstElement::Node(right)]),
  )

  let visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: None,
    stop_kind: None,
  }
  root.walk(visitor, start=1, end=2)
  inspect(
    visitor.log.join("|"),
    content="enter:0@0-2|enter:2@1-2|token:12@1-2:b|exit:2@1-2|exit:0@0-2",
  )
}

///|
test "SyntaxNode::walk visits nested trailing zero-width elements in source order with intact parent links" {
  // Left [0,1) -> inner [0,1) { "a"@0-1, zw_inner@1-1 }, zw_outer_node [1,1) { zw_tok@1-1 }
  let inner = CstNode(RawKind(1), [
    syntax_visitor_token(10, "a"),
    syntax_visitor_token(11, ""),
  ])
  let zw_outer_node = CstNode(RawKind(3), [syntax_visitor_token(12, "")])
  let left = CstNode(RawKind(1), [
    CstElement::Node(inner),
    CstElement::Node(zw_outer_node),
  ])
  let right = CstNode(RawKind(2), [syntax_visitor_token(13, "b")])
  let root = SyntaxNode(
    CstNode(RawKind(0), [CstElement::Node(left), CstElement::Node(right)]),
  )

  let visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: None,
    stop_kind: None,
  }
  root.walk(visitor, start=1, end=2)
  inspect(
    visitor.log.join("|"),
    content="enter:0@0-2|token:11@1-1:|enter:3@1-1|token:12@1-1:|exit:3@1-1|enter:2@1-2|token:13@1-2:b|exit:2@1-2|exit:0@0-2",
  )
}

///|
priv struct DepthCheckVisitor {
  mut visited : Int32
  mut all_valid : Bool
}

///|
impl SyntaxVisitor for DepthCheckVisitor with fn enter_node(self, node) {
  if node.kind() == RawKind(99) {
    self.visited = self.visited + 1
    // Every zero-length node sits at end=depth_of_spine, and its parent chain
    // must reach the root node (kind 0).
    let mut top = node
    while top.parent() is Some(p) {
      top = p
    }
    if top.kind() != RawKind(0) {
      self.all_valid = false
    }
  }
  WalkControl::Continue
}

///|
test "SyntaxNode::walk reuses materialized spine parents across many zero-width levels" {
  let empty = syntax_visitor_node(99, [])
  let mut left = CstNode(RawKind(1), [syntax_visitor_token(10, "a"), empty])
  for _ in 1..<256 {
    left = CstNode(RawKind(1), [CstElement::Node(left), empty])
  }
  let right = CstNode(RawKind(2), [syntax_visitor_token(12, "b")])
  let root = SyntaxNode(
    CstNode(RawKind(0), [CstElement::Node(left), CstElement::Node(right)]),
  )
  let visitor = DepthCheckVisitor::{ visited: 0, all_valid: true, }
  root.walk(visitor, start=1, end=2)
  assert_eq(visitor.visited, 256)
  assert_eq(visitor.all_valid, true)
}

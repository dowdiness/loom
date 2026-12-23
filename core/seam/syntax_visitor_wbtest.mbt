///|
struct RecordingSyntaxVisitor {
  log : Array[String]
  skip_kind : RawKind?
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
  match self.skip_kind {
    Some(kind) => node.kind() != kind
    None => true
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
  let visitor = RecordingSyntaxVisitor::{ log: [], skip_kind: None, }

  SyntaxNode(root).walk(visitor)

  inspect(
    visitor.log.join("|"),
    content="enter:0@0-5|token:1@0-1:a|enter:2@1-2|token:3@1-2:b|exit:2@1-2|token:4@2-3:c|enter:5@3-4|token:6@3-4:d|exit:5@3-4|token:7@4-5:e|exit:0@0-5",
  )
}

///|
test "SyntaxNode::walk skips subtree when enter_node returns false" {
  let root = CstNode(RawKind(0), [
    syntax_visitor_node(9, [syntax_visitor_token(1, "x")]),
    syntax_visitor_token(2, "y"),
  ])
  let visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: Some(RawKind(9)),
  }

  SyntaxNode(root).walk(visitor)

  inspect(
    visitor.log.join("|"),
    content="enter:0@0-2|enter:9@0-1|token:2@1-2:y|exit:0@0-2",
  )
}

///|
priv struct TokenOnlyVisitor {
  tokens : Array[String]
}

///|
impl SyntaxVisitor for TokenOnlyVisitor with fn visit_token(self, token) {
  self.tokens.push(token.text().to_owned())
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
test "SyntaxNode::walk_range prunes out-of-range subtrees and preserves order" {
  // a@[0,1), node2(b@[1,2)), c@[2,3), node5(d@[3,4)), e@[4,5)
  let root = CstNode(RawKind(0), [
    syntax_visitor_token(1, "a"),
    syntax_visitor_node(2, [syntax_visitor_token(3, "b")]),
    syntax_visitor_token(4, "c"),
    syntax_visitor_node(5, [syntax_visitor_token(6, "d")]),
    syntax_visitor_token(7, "e"),
  ])
  let visitor = RecordingSyntaxVisitor::{ log: [], skip_kind: None, }
  SyntaxNode(root).walk_range(start=1, end=3, visitor)
  inspect(
    visitor.log.join("|"),
    content="enter:0@0-5|enter:2@1-2|token:3@1-2:b|exit:2@1-2|token:4@2-3:c|exit:0@0-5",
  )

  // Empty & inverted ranges invoke zero callbacks
  let empty_visitor = RecordingSyntaxVisitor::{ log: [], skip_kind: None, }
  SyntaxNode(root).walk_range(start=2, end=2, empty_visitor)
  SyntaxNode(root).walk_range(start=4, end=1, empty_visitor)
  SyntaxNode(root).walk_range(start=5, end=10, empty_visitor)
  assert_eq(empty_visitor.log.length(), 0)
}

///|
test "SyntaxNode::walk_range respects enter_node skip, zero-length, wide nodes, and parents" {
  let children : Array[CstElement] = [
    for i in 0..<12 => {
      syntax_visitor_node(10 + i, [syntax_visitor_token(100 + i, "xx")])
    }
  ]
  let root = SyntaxNode(CstNode(RawKind(0), children), offset=50)
  // Child i is at [50 + 2*i, 52 + 2*i). Query [56, 60) hits i=3 ([56,58)) and i=4 ([58,60)).
  let visitor = RecordingSyntaxVisitor::{
    log: [],
    skip_kind: Some(RawKind(13)),
  }
  root.walk_range(start=56, end=60, visitor)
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
  let zw_visitor = RecordingSyntaxVisitor::{ log: [], skip_kind: None, }
  zw.walk_range(start=0, end=2, zw_visitor)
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
  true
}

///|
test "SyntaxNode::walk_range preserves parent pointers on visited children" {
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
  root.walk_range(start=12, end=14, visitor)
  assert_eq(visitor.checked_children, 1)
  assert_eq(visitor.all_parents_match_root, true)
}

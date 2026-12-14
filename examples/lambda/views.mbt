///|
// Typed SyntaxNode view types for the lambda calculus grammar.
//
// Each view wraps a SyntaxNode and exposes named, typed accessors.
// Use ViewType::cast(n) to narrow a SyntaxNode to a specific view;
// cast returns None when the node's kind doesn't match.
//
// Pattern:
//   let syn = parser.parse().syntax
//   let source = syn.children()[0]
//   match LambdaExprView::cast(source) {
//     Some(v) => println(v.param())
//     None    => ...
//   }

// ─── LambdaExpr ──────────────────────────────────────────────────────────────

///|
pub struct LambdaExprView {
  node : @seam.SyntaxNode
}

///|
pub fn LambdaExprView::cast(n : @seam.SyntaxNode) -> LambdaExprView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.LambdaExpr {
    Some({ node: n, })
  } else {
    None
  }
}

///|
pub impl @seam.AstView for LambdaExprView with fn syntax_node(self) {
  self.node
}

///|
fn child_of_kind(
  node : @seam.SyntaxNode,
  target : @syntax.SyntaxKind,
) -> @seam.SyntaxNode? {
  node
  .children()
  .iter()
  .find_first(child => @syntax.SyntaxKind::from_raw(child.kind()) == target)
}

///|
/// The first bound parameter name (e.g. "x" in `(x) => body`).
pub fn LambdaExprView::param(self : LambdaExprView) -> String {
  match self.params() {
    [first, ..] => first
    [] => ""
  }
}

///|
fn param_names_from_param_list(node : @seam.SyntaxNode) -> Array[String] {
  node
  .elements()
  .filter_map(elem => {
    match elem {
      @seam.SyntaxElement::Token(t) =>
        if @syntax.SyntaxKind::from_raw(t.kind()) == @syntax.IdentToken {
          Some(t.text().to_owned())
        } else {
          None
        }
      _ => None
    }
  })
  .to_array()
}

///|
/// All bound parameter names in source order.
pub fn LambdaExprView::params(self : LambdaExprView) -> Array[String] {
  match child_of_kind(self.node, @syntax.ParamList) {
    Some(param_list) => param_names_from_param_list(param_list)
    None =>
      match self.node.token_of_kind(@syntax.IdentToken.to_raw()) {
        Some(t) if !t.text().is_empty() => [t.text().to_owned()]
        _ => []
      }
  }
}

///|
/// The body expression, skipping ParamList and TypeAnnot helper nodes.
pub fn LambdaExprView::body(self : LambdaExprView) -> @seam.SyntaxNode? {
  self.node
  .children()
  .find_first(child => {
    let kind = @syntax.SyntaxKind::from_raw(child.kind())
    kind != @syntax.ParamList && kind != @syntax.TypeAnnot
  })
}

///|
pub impl ToJson for LambdaExprView with fn to_json(self) -> Json {
  let body_json : Json = match self.body() {
    Some(b) => b.to_json()
    None => Json::null()
  }
  {
    "kind": "LambdaExpr",
    "param": self.param(),
    "params": self.params(),
    "start": (self.node.start() : Int32),
    "end": (self.node.end() : Int32),
    "body": body_json,
  }
}

// ─── AppExpr ─────────────────────────────────────────────────────────────────

///|
pub struct AppExprView {
  node : @seam.SyntaxNode
}

///|
pub fn AppExprView::cast(n : @seam.SyntaxNode) -> AppExprView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.AppExpr {
    Some({ node: n, })
  } else {
    None
  }
}

///|
pub impl @seam.AstView for AppExprView with fn syntax_node(self) {
  self.node
}

///|
/// The function being applied (first interior-node child).
pub fn AppExprView::func(self : AppExprView) -> @seam.SyntaxNode? {
  self.node.nth_child(0)
}

///|
/// The first argument (second interior-node child). Covers the common n=2 case.
/// For chains like `f x y z`, use `args()` to access all arguments.
pub fn AppExprView::arg(self : AppExprView) -> @seam.SyntaxNode? {
  self.node.nth_child(1)
}

///|
/// All argument nodes (children[1..]).
/// The grammar produces flat n-ary AppExpr nodes for chains like `f x y z`.
/// Use this method to access all arguments; `func()` gives the callee.
pub fn AppExprView::args(self : AppExprView) -> Array[@seam.SyntaxNode] {
  self.node.children().drop(1).to_array()
}

///|
pub impl ToJson for AppExprView with fn to_json(self) -> Json {
  let func_json : Json = match self.func() {
    Some(n) => n.to_json()
    None => Json::null()
  }
  {
    "kind": "AppExpr",
    "start": (self.node.start() : Int32),
    "end": (self.node.end() : Int32),
    "func": func_json,
    "args": self.args().map(fn(n) { n.to_json() }),
  }
}

// ─── BinaryExpr ──────────────────────────────────────────────────────────────

///|
pub struct BinaryExprView {
  node : @seam.SyntaxNode
}

///|
pub fn BinaryExprView::cast(n : @seam.SyntaxNode) -> BinaryExprView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.BinaryExpr {
    Some({ node: n, })
  } else {
    None
  }
}

///|
pub impl @seam.AstView for BinaryExprView with fn syntax_node(self) {
  self.node
}

///|
/// First operand (leftmost, nth_child(0)).
pub fn BinaryExprView::lhs(self : BinaryExprView) -> @seam.SyntaxNode? {
  self.node.nth_child(0)
}

///|
/// Second operand (nth_child(1)). For chains like `1 + 2 + 3` the CST is
/// flat (3 operand children); use `operands()` to access all of them.
pub fn BinaryExprView::rhs(self : BinaryExprView) -> @seam.SyntaxNode? {
  self.node.nth_child(1)
}

///|
/// All operand nodes in source order. For `1 + 2 + 3` this returns [1, 2, 3].
pub fn BinaryExprView::operands(
  self : BinaryExprView,
) -> Array[@seam.SyntaxNode] {
  self.node.children().to_array()
}

///|
/// The first operator token kind (Plus or Minus).
/// For the full operator sequence use `ops()`.
pub fn BinaryExprView::op(self : BinaryExprView) -> @ast.Bop? {
  let (_nodes, tokens) = self.node.nodes_and_tokens()
  tokens
  .iter()
  .filter_map(t => {
    if t.kind() == @syntax.PlusToken.to_raw() {
      Some(@ast.Bop::Plus)
    } else if t.kind() == @syntax.MinusToken.to_raw() {
      Some(@ast.Bop::Minus)
    } else {
      None
    }
  })
  .next()
}

///|
/// All operator kinds in source order. For `1 + 2 - 3` returns [Plus, Minus].
pub fn BinaryExprView::ops(self : BinaryExprView) -> Array[@ast.Bop] {
  let (_nodes, tokens) = self.node.nodes_and_tokens()
  tokens
  .iter()
  .filter_map(t => {
    if t.kind() == @syntax.PlusToken.to_raw() {
      Some(@ast.Bop::Plus)
    } else if t.kind() == @syntax.MinusToken.to_raw() {
      Some(@ast.Bop::Minus)
    } else {
      None
    }
  })
  .to_array()
}

///|
pub impl ToJson for BinaryExprView with fn to_json(self) -> Json {
  let ops_json : Array[Json] = self
    .ops()
    .map(fn(op) {
      match op {
        @ast.Bop::Plus => ("+" : Json)
        @ast.Bop::Minus => ("-" : Json)
      }
    })
  {
    "kind": "BinaryExpr",
    "start": (self.node.start() : Int32),
    "end": (self.node.end() : Int32),
    "operands": self.operands().map(fn(n) { n.to_json() }),
    "ops": ops_json,
  }
}

// ─── IfExpr ──────────────────────────────────────────────────────────────────

///|
pub struct IfExprView {
  node : @seam.SyntaxNode
}

///|
pub fn IfExprView::cast(n : @seam.SyntaxNode) -> IfExprView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.IfExpr {
    Some({ node: n, })
  } else {
    None
  }
}

///|
pub impl @seam.AstView for IfExprView with fn syntax_node(self) {
  self.node
}

///|
pub fn IfExprView::condition(self : IfExprView) -> @seam.SyntaxNode? {
  self.node.nth_child(0)
}

///|
pub fn IfExprView::then_branch(self : IfExprView) -> @seam.SyntaxNode? {
  self.node.nth_child(1)
}

///|
pub fn IfExprView::else_branch(self : IfExprView) -> @seam.SyntaxNode? {
  self.node.nth_child(2)
}

///|
pub impl ToJson for IfExprView with fn to_json(self) -> Json {
  let cond_json : Json = match self.condition() {
    Some(n) => n.to_json()
    None => Json::null()
  }
  let then_json : Json = match self.then_branch() {
    Some(n) => n.to_json()
    None => Json::null()
  }
  let else_json : Json = match self.else_branch() {
    Some(n) => n.to_json()
    None => Json::null()
  }
  {
    "kind": "IfExpr",
    "start": (self.node.start() : Int32),
    "end": (self.node.end() : Int32),
    "condition": cond_json,
    "then": then_json,
    "else": else_json,
  }
}

// ─── ParenExpr ───────────────────────────────────────────────────────────────

///|
pub struct ParenExprView {
  node : @seam.SyntaxNode
}

///|
pub fn ParenExprView::cast(n : @seam.SyntaxNode) -> ParenExprView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.ParenExpr {
    Some({ node: n, })
  } else {
    None
  }
}

///|
pub impl @seam.AstView for ParenExprView with fn syntax_node(self) {
  self.node
}

///|
pub fn ParenExprView::inner(self : ParenExprView) -> @seam.SyntaxNode? {
  self.node.nth_child(0)
}

///|
pub impl ToJson for ParenExprView with fn to_json(self) -> Json {
  let inner_json : Json = match self.inner() {
    Some(n) => n.to_json()
    None => Json::null()
  }
  {
    "kind": "ParenExpr",
    "start": (self.node.start() : Int32),
    "end": (self.node.end() : Int32),
    "inner": inner_json,
  }
}

// ─── IntLiteral ──────────────────────────────────────────────────────────────

///|
pub struct IntLiteralView {
  node : @seam.SyntaxNode
}

///|
pub fn IntLiteralView::cast(n : @seam.SyntaxNode) -> IntLiteralView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.IntLiteral {
    Some({ node: n, })
  } else {
    None
  }
}

///|
pub impl @seam.AstView for IntLiteralView with fn syntax_node(self) {
  self.node
}

///|
/// Parse and return the integer value. Returns None if the token text is not
/// a valid integer (should not happen in a well-formed tree).
pub fn IntLiteralView::value(self : IntLiteralView) -> Int32? {
  match self.node.token_of_kind(@syntax.IntToken.to_raw()) {
    None => None
    Some(t) => {
      let n = @string.parse_int(t.text()) catch { _ => return None }
      Some(n)
    }
  }
}

///|
pub impl ToJson for IntLiteralView with fn to_json(self) -> Json {
  let v : Int32 = self.value().unwrap_or(0)
  {
    "kind": "IntLiteral",
    "value": (v : Int32),
    "start": (self.node.start() : Int32),
    "end": (self.node.end() : Int32),
  }
}

// ─── VarRef ──────────────────────────────────────────────────────────────────

///|
pub struct VarRefView {
  node : @seam.SyntaxNode
}

///|
pub fn VarRefView::cast(n : @seam.SyntaxNode) -> VarRefView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.VarRef {
    Some({ node: n, })
  } else {
    None
  }
}

///|
pub impl @seam.AstView for VarRefView with fn syntax_node(self) {
  self.node
}

///|
pub fn VarRefView::name(self : VarRefView) -> String {
  self.node
  .token_of_kind(@syntax.IdentToken.to_raw())
  .map_or("", t => t.text().to_owned())
}

///|
pub impl ToJson for VarRefView with fn to_json(self) -> Json {
  {
    "kind": "VarRef",
    "name": self.name(),
    "start": (self.node.start() : Int32),
    "end": (self.node.end() : Int32),
  }
}

// ─── LetDef ──────────────────────────────────────────────────────────────────

///|
pub struct LetDefView {
  node : @seam.SyntaxNode
}

///|
pub fn LetDefView::cast(n : @seam.SyntaxNode) -> LetDefView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.LetDef {
    Some({ node: n, })
  } else {
    None
  }
}

///|
pub impl @seam.AstView for LetDefView with fn syntax_node(self) {
  self.node
}

///|
/// The binding name (first IdentToken in the node).
pub fn LetDefView::name(self : LetDefView) -> String {
  self.node
  .token_of_kind(@syntax.IdentToken.to_raw())
  .map_or("", t => t.text().to_owned())
}

///|
/// Get the initializer expression — the body after `=`.
/// Skips ParamList if present.
pub fn LetDefView::init(self : LetDefView) -> @seam.SyntaxNode? {
  self.node
  .children()
  .find_first(child => {
    @syntax.SyntaxKind::from_raw(child.kind()) != @syntax.ParamList
  })
}

///|
/// Get the parameter names from the ParamList, if present.
/// Returns empty array for value bindings (no ParamList).
pub fn LetDefView::params(self : LetDefView) -> Array[String] {
  match child_of_kind(self.node, @syntax.ParamList) {
    None => []
    Some(child) => param_names_from_param_list(child)
  }
}

///|
pub impl ToJson for LetDefView with fn to_json(self) -> Json {
  let init_json : Json = match self.init() {
    Some(n) => n.to_json()
    None => Json::null()
  }
  {
    "kind": "LetDef",
    "name": self.name(),
    "start": (self.node.start() : Int32),
    "end": (self.node.end() : Int32),
    "init": init_json,
  }
}

// ─── BlockExpr ──────────────────────────────────────────────────────────────

///|
pub struct BlockExprView {
  node : @seam.SyntaxNode
}

///|
pub fn BlockExprView::cast(n : @seam.SyntaxNode) -> BlockExprView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.BlockExpr {
    Some({ node: n, })
  } else {
    None
  }
}

///|
pub impl @seam.AstView for BlockExprView with fn syntax_node(self) {
  self.node
}

///|
/// Let definitions contained directly in the block, in source order.
pub fn BlockExprView::defs(self : BlockExprView) -> Array[LetDefView] {
  self.node.children().filter_map(LetDefView::cast).to_array()
}

///|
/// The optional trailing expression after any block-local definitions.
pub fn BlockExprView::body(self : BlockExprView) -> @seam.SyntaxNode? {
  self.node.children().find_first(child => LetDefView::cast(child) is None)
}

///|
pub impl ToJson for BlockExprView with fn to_json(self) -> Json {
  let body_json : Json = match self.body() {
    Some(n) => n.to_json()
    None => Json::null()
  }
  {
    "kind": "BlockExpr",
    "start": (self.node.start() : Int32),
    "end": (self.node.end() : Int32),
    "defs": self.defs().map(fn(v) { v.to_json() }),
    "body": body_json,
  }
}

// ─── HoleLiteral ────────────────────────────────────────────────────────────

///|
pub struct HoleLiteralView {
  node : @seam.SyntaxNode
}

///|
pub fn HoleLiteralView::cast(n : @seam.SyntaxNode) -> HoleLiteralView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.HoleLiteral {
    Some({ node: n, })
  } else {
    None
  }
}

///|
pub impl @seam.AstView for HoleLiteralView with fn syntax_node(self) {
  self.node
}

///|
pub impl ToJson for HoleLiteralView with fn to_json(self) -> Json {
  {
    "kind": "HoleLiteral",
    "start": (self.node.start() : Int32),
    "end": (self.node.end() : Int32),
  }
}

// ─── TypeAnnot ──────────────────────────────────────────────────────────────

///|
pub struct TypeAnnotView {
  node : @seam.SyntaxNode
}

///|
pub fn TypeAnnotView::cast(n : @seam.SyntaxNode) -> TypeAnnotView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.TypeAnnot {
    Some({ node: n, })
  } else {
    None
  }
}

///|
pub impl @seam.AstView for TypeAnnotView with fn syntax_node(self) {
  self.node
}

///|
/// Extract the Type from a TypeAnnot CST node.
pub fn TypeAnnotView::to_type(self : TypeAnnotView) -> @typecheck.Type? {
  match self.node.nth_child(0) {
    None => None
    Some(type_node) => cst_to_type(type_node)
  }
}

///|
fn cst_to_type(node : @seam.SyntaxNode) -> @typecheck.Type? {
  match @syntax.SyntaxKind::from_raw(node.kind()) {
    @syntax.TypeInt => Some(@typecheck.Type::TInt)
    @syntax.TypeUnit => Some(@typecheck.Type::TUnit)
    @syntax.TypeArrow =>
      match (node.nth_child(0), node.nth_child(1)) {
        (Some(l), Some(r)) =>
          match (cst_to_type(l), cst_to_type(r)) {
            (Some(lt), Some(rt)) => Some(@typecheck.Type::TArrow(lt, rt))
            _ => None
          }
        _ => None
      }
    _ => None
  }
}

///|
pub extend AppExprView with @dowdiness/seam.AstView::{syntax_node}

///|
pub extend AppExprView with ToJson::{to_json}

///|
pub extend BinaryExprView with @dowdiness/seam.AstView::{syntax_node}

///|
pub extend BinaryExprView with ToJson::{to_json}

///|
pub extend BlockExprView with @dowdiness/seam.AstView::{syntax_node}

///|
pub extend BlockExprView with ToJson::{to_json}

///|
pub extend HoleLiteralView with @dowdiness/seam.AstView::{syntax_node}

///|
pub extend HoleLiteralView with ToJson::{to_json}

///|
pub extend IfExprView with @dowdiness/seam.AstView::{syntax_node}

///|
pub extend IfExprView with ToJson::{to_json}

///|
pub extend IntLiteralView with @dowdiness/seam.AstView::{syntax_node}

///|
pub extend IntLiteralView with ToJson::{to_json}

///|
pub extend LambdaExprView with @dowdiness/seam.AstView::{syntax_node}

///|
pub extend LambdaExprView with ToJson::{to_json}

///|
pub extend LetDefView with @dowdiness/seam.AstView::{syntax_node}

///|
pub extend LetDefView with ToJson::{to_json}

///|
pub extend ParenExprView with @dowdiness/seam.AstView::{syntax_node}

///|
pub extend ParenExprView with ToJson::{to_json}

///|
pub extend TypeAnnotView with @dowdiness/seam.AstView::{syntax_node}

///|
pub extend VarRefView with @dowdiness/seam.AstView::{syntax_node}

///|
pub extend VarRefView with ToJson::{to_json}

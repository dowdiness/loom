///|
// Typed positioned SyntaxNode view types for the lambda calculus grammar.
//
// Each view wraps a `@seam.SyntaxNode` as an unboxed single-field tuple struct.
// Position-independent queries delegate to the corresponding green `*Cst` view
// in `cst_views.mbt`; only child queries that preserve source offsets/parents
// and JSON serialization with spans live here.

// ─── LambdaExpr ──────────────────────────────────────────────────────────────

///|
pub struct LambdaExprView(@seam.SyntaxNode)

///|
pub fn LambdaExprView::cast(n : @seam.SyntaxNode) -> LambdaExprView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.LambdaExpr {
    Some(LambdaExprView(n))
  } else {
    None
  }
}

///|
pub impl @seam.AstView for LambdaExprView with fn syntax_node(self) {
  self.0
}

///|
/// The first bound parameter name (e.g. "x" in `(x) => body`).
pub fn LambdaExprView::param(self : LambdaExprView) -> String {
  LambdaExprCst(self.0.cst_node()).param()
}

///|
/// All bound parameter names in source order.
pub fn LambdaExprView::params(self : LambdaExprView) -> Array[String] {
  LambdaExprCst(self.0.cst_node()).params()
}

///|
/// The body expression, skipping ParamList and TypeAnnot helper nodes.
pub fn LambdaExprView::body(self : LambdaExprView) -> @seam.SyntaxNode? {
  self.0.children().find_first(child => is_lambda_body_child(child.kind()))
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
    "start": (self.0.start() : Int32),
    "end": (self.0.end() : Int32),
    "body": body_json,
  }
}

// ─── AppExpr ─────────────────────────────────────────────────────────────────

///|
pub struct AppExprView(@seam.SyntaxNode)

///|
pub fn AppExprView::cast(n : @seam.SyntaxNode) -> AppExprView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.AppExpr {
    Some(AppExprView(n))
  } else {
    None
  }
}

///|
pub impl @seam.AstView for AppExprView with fn syntax_node(self) {
  self.0
}

///|
/// The function being applied (first interior-node child).
pub fn AppExprView::func(self : AppExprView) -> @seam.SyntaxNode? {
  self.0.nth_child(0)
}

///|
/// The first argument (second interior-node child). Covers the common n=2 case.
/// For chains like `f x y z`, use `args()` to access all arguments.
pub fn AppExprView::arg(self : AppExprView) -> @seam.SyntaxNode? {
  self.0.nth_child(1)
}

///|
/// All argument nodes (children[1..]).
/// The grammar produces flat n-ary AppExpr nodes for chains like `f x y z`.
/// Use this method to access all arguments; `func()` gives the callee.
pub fn AppExprView::args(self : AppExprView) -> Array[@seam.SyntaxNode] {
  self.0.children().drop(1).to_array()
}

///|
pub impl ToJson for AppExprView with fn to_json(self) -> Json {
  let func_json : Json = match self.func() {
    Some(n) => n.to_json()
    None => Json::null()
  }
  {
    "kind": "AppExpr",
    "start": (self.0.start() : Int32),
    "end": (self.0.end() : Int32),
    "func": func_json,
    "args": self.args().map(fn(n) { n.to_json() }),
  }
}

// ─── BinaryExpr ──────────────────────────────────────────────────────────────

///|
pub struct BinaryExprView(@seam.SyntaxNode)

///|
pub fn BinaryExprView::cast(n : @seam.SyntaxNode) -> BinaryExprView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.BinaryExpr {
    Some(BinaryExprView(n))
  } else {
    None
  }
}

///|
pub impl @seam.AstView for BinaryExprView with fn syntax_node(self) {
  self.0
}

///|
/// First operand (leftmost, nth_child(0)).
pub fn BinaryExprView::lhs(self : BinaryExprView) -> @seam.SyntaxNode? {
  self.0.nth_child(0)
}

///|
/// Second operand (nth_child(1)). For chains like `1 + 2 + 3` the CST is
/// flat (3 operand children); use `operands()` to access all of them.
pub fn BinaryExprView::rhs(self : BinaryExprView) -> @seam.SyntaxNode? {
  self.0.nth_child(1)
}

///|
/// All operand nodes in source order. For `1 + 2 + 3` this returns [1, 2, 3].
pub fn BinaryExprView::operands(
  self : BinaryExprView,
) -> Array[@seam.SyntaxNode] {
  self.0.children().to_array()
}

///|
/// The first operator token kind (Plus or Minus).
/// For the full operator sequence use `ops()`.
pub fn BinaryExprView::op(self : BinaryExprView) -> @ast.Bop? {
  BinaryExprCst(self.0.cst_node()).op()
}

///|
/// All operator kinds in source order. For `1 + 2 - 3` returns [Plus, Minus].
pub fn BinaryExprView::ops(self : BinaryExprView) -> Array[@ast.Bop] {
  BinaryExprCst(self.0.cst_node()).ops().to_array()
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
    "start": (self.0.start() : Int32),
    "end": (self.0.end() : Int32),
    "operands": self.operands().map(fn(n) { n.to_json() }),
    "ops": ops_json,
  }
}

// ─── IfExpr ──────────────────────────────────────────────────────────────────

///|
pub struct IfExprView(@seam.SyntaxNode)

///|
pub fn IfExprView::cast(n : @seam.SyntaxNode) -> IfExprView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.IfExpr {
    Some(IfExprView(n))
  } else {
    None
  }
}

///|
pub impl @seam.AstView for IfExprView with fn syntax_node(self) {
  self.0
}

///|
pub fn IfExprView::condition(self : IfExprView) -> @seam.SyntaxNode? {
  self.0.nth_child(0)
}

///|
pub fn IfExprView::then_branch(self : IfExprView) -> @seam.SyntaxNode? {
  self.0.nth_child(1)
}

///|
pub fn IfExprView::else_branch(self : IfExprView) -> @seam.SyntaxNode? {
  self.0.nth_child(2)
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
    "start": (self.0.start() : Int32),
    "end": (self.0.end() : Int32),
    "condition": cond_json,
    "then": then_json,
    "else": else_json,
  }
}

// ─── ParenExpr ───────────────────────────────────────────────────────────────

///|
pub struct ParenExprView(@seam.SyntaxNode)

///|
pub fn ParenExprView::cast(n : @seam.SyntaxNode) -> ParenExprView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.ParenExpr {
    Some(ParenExprView(n))
  } else {
    None
  }
}

///|
pub impl @seam.AstView for ParenExprView with fn syntax_node(self) {
  self.0
}

///|
pub fn ParenExprView::inner(self : ParenExprView) -> @seam.SyntaxNode? {
  self.0.nth_child(0)
}

///|
pub impl ToJson for ParenExprView with fn to_json(self) -> Json {
  let inner_json : Json = match self.inner() {
    Some(n) => n.to_json()
    None => Json::null()
  }
  {
    "kind": "ParenExpr",
    "start": (self.0.start() : Int32),
    "end": (self.0.end() : Int32),
    "inner": inner_json,
  }
}

// ─── IntLiteral ──────────────────────────────────────────────────────────────

///|
pub struct IntLiteralView(@seam.SyntaxNode)

///|
pub fn IntLiteralView::cast(n : @seam.SyntaxNode) -> IntLiteralView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.IntLiteral {
    Some(IntLiteralView(n))
  } else {
    None
  }
}

///|
pub impl @seam.AstView for IntLiteralView with fn syntax_node(self) {
  self.0
}

///|
/// Parse and return the integer value. Returns None if the token text is not
/// a valid integer (should not happen in a well-formed tree).
pub fn IntLiteralView::value(self : IntLiteralView) -> Int32? {
  IntLiteralCst(self.0.cst_node()).value()
}

///|
pub impl ToJson for IntLiteralView with fn to_json(self) -> Json {
  let v : Int32 = self.value().unwrap_or(0)
  {
    "kind": "IntLiteral",
    "value": (v : Int32),
    "start": (self.0.start() : Int32),
    "end": (self.0.end() : Int32),
  }
}

// ─── VarRef ──────────────────────────────────────────────────────────────────

///|
pub struct VarRefView(@seam.SyntaxNode)

///|
pub fn VarRefView::cast(n : @seam.SyntaxNode) -> VarRefView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.VarRef {
    Some(VarRefView(n))
  } else {
    None
  }
}

///|
pub impl @seam.AstView for VarRefView with fn syntax_node(self) {
  self.0
}

///|
pub fn VarRefView::name(self : VarRefView) -> String {
  VarRefCst(self.0.cst_node()).name()
}

///|
pub impl ToJson for VarRefView with fn to_json(self) -> Json {
  {
    "kind": "VarRef",
    "name": self.name(),
    "start": (self.0.start() : Int32),
    "end": (self.0.end() : Int32),
  }
}

// ─── LetDef ──────────────────────────────────────────────────────────────────

///|
pub struct LetDefView(@seam.SyntaxNode)

///|
pub fn LetDefView::cast(n : @seam.SyntaxNode) -> LetDefView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.LetDef {
    Some(LetDefView(n))
  } else {
    None
  }
}

///|
pub impl @seam.AstView for LetDefView with fn syntax_node(self) {
  self.0
}

///|
/// The binding name (first IdentToken in the node).
pub fn LetDefView::name(self : LetDefView) -> String {
  LetDefCst(self.0.cst_node()).name()
}

///|
/// Get the initializer expression — the body after `=`.
/// Skips ParamList if present.
pub fn LetDefView::init(self : LetDefView) -> @seam.SyntaxNode? {
  self.0.children().find_first(child => is_let_init_child(child.kind()))
}

///|
/// Get the parameter names from the ParamList, if present.
/// Returns empty array for value bindings (no ParamList).
pub fn LetDefView::params(self : LetDefView) -> Array[String] {
  LetDefCst(self.0.cst_node()).params()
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
    "start": (self.0.start() : Int32),
    "end": (self.0.end() : Int32),
    "init": init_json,
  }
}

// ─── BlockExpr ──────────────────────────────────────────────────────────────

///|
pub struct BlockExprView(@seam.SyntaxNode)

///|
pub fn BlockExprView::cast(n : @seam.SyntaxNode) -> BlockExprView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.BlockExpr {
    Some(BlockExprView(n))
  } else {
    None
  }
}

///|
pub impl @seam.AstView for BlockExprView with fn syntax_node(self) {
  self.0
}

///|
/// Let definitions contained directly in the block, in source order.
pub fn BlockExprView::defs(self : BlockExprView) -> Array[LetDefView] {
  self.0.children().filter_map(LetDefView::cast).to_array()
}

///|
/// The optional trailing expression after any block-local definitions.
pub fn BlockExprView::body(self : BlockExprView) -> @seam.SyntaxNode? {
  self.0.children().find_first(child => is_block_body_child(child.kind()))
}

///|
pub impl ToJson for BlockExprView with fn to_json(self) -> Json {
  let body_json : Json = match self.body() {
    Some(n) => n.to_json()
    None => Json::null()
  }
  {
    "kind": "BlockExpr",
    "start": (self.0.start() : Int32),
    "end": (self.0.end() : Int32),
    "defs": self.defs().map(fn(v) { v.to_json() }),
    "body": body_json,
  }
}

// ─── HoleLiteral ────────────────────────────────────────────────────────────

///|
pub struct HoleLiteralView(@seam.SyntaxNode)

///|
pub fn HoleLiteralView::cast(n : @seam.SyntaxNode) -> HoleLiteralView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.HoleLiteral {
    Some(HoleLiteralView(n))
  } else {
    None
  }
}

///|
pub impl @seam.AstView for HoleLiteralView with fn syntax_node(self) {
  self.0
}

///|
pub impl ToJson for HoleLiteralView with fn to_json(self) -> Json {
  {
    "kind": "HoleLiteral",
    "start": (self.0.start() : Int32),
    "end": (self.0.end() : Int32),
  }
}

// ─── TypeAnnot ──────────────────────────────────────────────────────────────

///|
pub struct TypeAnnotView(@seam.SyntaxNode)

///|
pub fn TypeAnnotView::cast(n : @seam.SyntaxNode) -> TypeAnnotView? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.TypeAnnot {
    Some(TypeAnnotView(n))
  } else {
    None
  }
}

///|
pub impl @seam.AstView for TypeAnnotView with fn syntax_node(self) {
  self.0
}

///|
/// Extract the Type from a TypeAnnot CST node.
pub fn TypeAnnotView::to_type(self : TypeAnnotView) -> @typecheck.Type? {
  TypeAnnotCst(self.0.cst_node()).to_type()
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

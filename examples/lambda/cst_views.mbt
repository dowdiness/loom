// Zero-cost unboxed green-tree typed views over `@seam.CstNode`.
//
// Each view is a single-field tuple struct (`struct FooCst(@seam.CstNode)`),
// which MoonBit guarantees to unbox with zero heap overhead. These views are
// the single source of truth for position-independent structural extraction in
// `examples/lambda`: both `term_convert.mbt` and the positioned `SyntaxNode`
// views in `views.mbt` delegate to them.

///|
fn is_lambda_body_child(kind : @seam.RawKind) -> Bool {
  let k = @syntax.SyntaxKind::from_raw(kind)
  k != @syntax.ParamList && k != @syntax.TypeAnnot
}

///|
fn is_let_init_child(kind : @seam.RawKind) -> Bool {
  @syntax.SyntaxKind::from_raw(kind) != @syntax.ParamList
}

///|
fn is_block_body_child(kind : @seam.RawKind) -> Bool {
  @syntax.SyntaxKind::from_raw(kind) != @syntax.LetDef
}

///|
fn token_to_bop(kind : @seam.RawKind) -> @ast.Bop? {
  match @syntax.SyntaxKind::from_raw(kind) {
    @syntax.PlusToken => Some(@ast.Bop::Plus)
    @syntax.MinusToken => Some(@ast.Bop::Minus)
    _ => None
  }
}

// ─── ParamListCst ────────────────────────────────────────────────────────────

///|
pub struct ParamListCst(@seam.CstNode)

///|
pub fn ParamListCst::cast(n : @seam.CstNode) -> ParamListCst? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.ParamList {
    Some(ParamListCst(n))
  } else {
    None
  }
}

///|
pub fn ParamListCst::cst_node(self : ParamListCst) -> @seam.CstNode {
  self.0
}

///|
/// Parameter names in source order.
pub fn ParamListCst::names(self : ParamListCst) -> Array[String] {
  self.0
  .tokens_of_kind(@syntax.IdentToken)
  .map(t => t.text().to_owned())
  .to_array()
}

// ─── LambdaExprCst ───────────────────────────────────────────────────────────

///|
pub struct LambdaExprCst(@seam.CstNode)

///|
pub fn LambdaExprCst::cast(n : @seam.CstNode) -> LambdaExprCst? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.LambdaExpr {
    Some(LambdaExprCst(n))
  } else {
    None
  }
}

///|
pub fn LambdaExprCst::cst_node(self : LambdaExprCst) -> @seam.CstNode {
  self.0
}

///|
/// All bound parameter names in source order.
pub fn LambdaExprCst::params(self : LambdaExprCst) -> Array[String] {
  match self.0.child_of_kind(@syntax.ParamList) {
    Some(param_list) => ParamListCst(param_list).names()
    None =>
      match self.0.token_of_kind(@syntax.IdentToken) {
        Some(t) if !t.text().is_empty() => [t.text().to_owned()]
        _ => []
      }
  }
}

///|
/// The first bound parameter name (e.g. "x" in `(x) => body`).
pub fn LambdaExprCst::param(self : LambdaExprCst) -> String {
  let owner = self.0.child_of_kind(@syntax.ParamList).unwrap_or(self.0)
  owner.token_of_kind(@syntax.IdentToken).map_or("", t => t.text().to_owned())
}

///|
/// The body expression, skipping ParamList and TypeAnnot helper nodes.
pub fn LambdaExprCst::body(self : LambdaExprCst) -> @seam.CstNode? {
  self.0.children().find_first(child => is_lambda_body_child(child.kind()))
}

// ─── LetDefCst ───────────────────────────────────────────────────────────────

///|
pub struct LetDefCst(@seam.CstNode)

///|
pub fn LetDefCst::cast(n : @seam.CstNode) -> LetDefCst? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.LetDef {
    Some(LetDefCst(n))
  } else {
    None
  }
}

///|
pub fn LetDefCst::cst_node(self : LetDefCst) -> @seam.CstNode {
  self.0
}

///|
/// The binding name (first IdentToken in the node).
pub fn LetDefCst::name(self : LetDefCst) -> String {
  self.0.token_of_kind(@syntax.IdentToken).map_or("", t => t.text().to_owned())
}

///|
/// Parameter names from the ParamList, if present.
/// Returns empty array for value bindings (no ParamList).
pub fn LetDefCst::params(self : LetDefCst) -> Array[String] {
  match self.0.child_of_kind(@syntax.ParamList) {
    Some(param_list) => ParamListCst(param_list).names()
    None => []
  }
}

///|
/// Initializer expression (first child skipping ParamList).
pub fn LetDefCst::init(self : LetDefCst) -> @seam.CstNode? {
  self.0.children().find_first(child => is_let_init_child(child.kind()))
}

// ─── AppExprCst ──────────────────────────────────────────────────────────────

///|
pub struct AppExprCst(@seam.CstNode)

///|
pub fn AppExprCst::cast(n : @seam.CstNode) -> AppExprCst? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.AppExpr {
    Some(AppExprCst(n))
  } else {
    None
  }
}

///|
pub fn AppExprCst::cst_node(self : AppExprCst) -> @seam.CstNode {
  self.0
}

///|
pub fn AppExprCst::func(self : AppExprCst) -> @seam.CstNode? {
  self.0.nth_child(0)
}

///|
pub fn AppExprCst::arg(self : AppExprCst) -> @seam.CstNode? {
  self.0.nth_child(1)
}

///|
pub fn AppExprCst::args(self : AppExprCst) -> Iter[@seam.CstNode] {
  self.0.children().drop(1)
}

// ─── BinaryExprCst ───────────────────────────────────────────────────────────

///|
pub struct BinaryExprCst(@seam.CstNode)

///|
pub fn BinaryExprCst::cast(n : @seam.CstNode) -> BinaryExprCst? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.BinaryExpr {
    Some(BinaryExprCst(n))
  } else {
    None
  }
}

///|
pub fn BinaryExprCst::cst_node(self : BinaryExprCst) -> @seam.CstNode {
  self.0
}

///|
pub fn BinaryExprCst::lhs(self : BinaryExprCst) -> @seam.CstNode? {
  self.0.nth_child(0)
}

///|
pub fn BinaryExprCst::rhs(self : BinaryExprCst) -> @seam.CstNode? {
  self.0.nth_child(1)
}

///|
pub fn BinaryExprCst::operands(self : BinaryExprCst) -> Iter[@seam.CstNode] {
  self.0.children()
}

///|
pub fn BinaryExprCst::op(self : BinaryExprCst) -> @ast.Bop? {
  self.ops().next()
}

///|
pub fn BinaryExprCst::ops(self : BinaryExprCst) -> Iter[@ast.Bop] {
  self.0.tokens().filter_map(t => token_to_bop(t.kind))
}

// ─── IfExprCst ───────────────────────────────────────────────────────────────

///|
pub struct IfExprCst(@seam.CstNode)

///|
pub fn IfExprCst::cast(n : @seam.CstNode) -> IfExprCst? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.IfExpr {
    Some(IfExprCst(n))
  } else {
    None
  }
}

///|
pub fn IfExprCst::cst_node(self : IfExprCst) -> @seam.CstNode {
  self.0
}

///|
pub fn IfExprCst::condition(self : IfExprCst) -> @seam.CstNode? {
  self.0.nth_child(0)
}

///|
pub fn IfExprCst::then_branch(self : IfExprCst) -> @seam.CstNode? {
  self.0.nth_child(1)
}

///|
pub fn IfExprCst::else_branch(self : IfExprCst) -> @seam.CstNode? {
  self.0.nth_child(2)
}

// ─── ParenExprCst ────────────────────────────────────────────────────────────

///|
pub struct ParenExprCst(@seam.CstNode)

///|
pub fn ParenExprCst::cast(n : @seam.CstNode) -> ParenExprCst? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.ParenExpr {
    Some(ParenExprCst(n))
  } else {
    None
  }
}

///|
pub fn ParenExprCst::cst_node(self : ParenExprCst) -> @seam.CstNode {
  self.0
}

///|
pub fn ParenExprCst::inner(self : ParenExprCst) -> @seam.CstNode? {
  self.0.nth_child(0)
}

// ─── IntLiteralCst ───────────────────────────────────────────────────────────

///|
pub struct IntLiteralCst(@seam.CstNode)

///|
pub fn IntLiteralCst::cast(n : @seam.CstNode) -> IntLiteralCst? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.IntLiteral {
    Some(IntLiteralCst(n))
  } else {
    None
  }
}

///|
pub fn IntLiteralCst::cst_node(self : IntLiteralCst) -> @seam.CstNode {
  self.0
}

///|
/// Parse and return the integer value. Returns None if the token text is not
/// a valid integer (should not happen in a well-formed tree).
pub fn IntLiteralCst::value(self : IntLiteralCst) -> Int32? {
  match self.0.token_of_kind(@syntax.IntToken) {
    None => None
    Some(t) => {
      let n = @string.parse_int(t.text()) catch { _ => return None }
      Some(n)
    }
  }
}

// ─── VarRefCst ───────────────────────────────────────────────────────────────

///|
pub struct VarRefCst(@seam.CstNode)

///|
pub fn VarRefCst::cast(n : @seam.CstNode) -> VarRefCst? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.VarRef {
    Some(VarRefCst(n))
  } else {
    None
  }
}

///|
pub fn VarRefCst::cst_node(self : VarRefCst) -> @seam.CstNode {
  self.0
}

///|
pub fn VarRefCst::name(self : VarRefCst) -> String {
  self.0.token_of_kind(@syntax.IdentToken).map_or("", t => t.text().to_owned())
}

// ─── BlockExprCst ────────────────────────────────────────────────────────────

///|
pub struct BlockExprCst(@seam.CstNode)

///|
pub fn BlockExprCst::cast(n : @seam.CstNode) -> BlockExprCst? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.BlockExpr {
    Some(BlockExprCst(n))
  } else {
    None
  }
}

///|
pub fn BlockExprCst::cst_node(self : BlockExprCst) -> @seam.CstNode {
  self.0
}

///|
pub fn BlockExprCst::defs(self : BlockExprCst) -> Iter[LetDefCst] {
  self.0.children().filter_map(LetDefCst::cast)
}

///|
pub fn BlockExprCst::body(self : BlockExprCst) -> @seam.CstNode? {
  self.0.children().find_first(child => is_block_body_child(child.kind()))
}

// ─── TypeAnnotCst ────────────────────────────────────────────────────────────

///|
pub struct TypeAnnotCst(@seam.CstNode)

///|
pub fn TypeAnnotCst::cast(n : @seam.CstNode) -> TypeAnnotCst? {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.TypeAnnot {
    Some(TypeAnnotCst(n))
  } else {
    None
  }
}

///|
pub fn TypeAnnotCst::cst_node(self : TypeAnnotCst) -> @seam.CstNode {
  self.0
}

///|
/// Extract the Type from a TypeAnnot CST node.
pub fn TypeAnnotCst::to_type(self : TypeAnnotCst) -> @typecheck.Type? {
  match self.0.nth_child(0) {
    None => None
    Some(type_node) => cst_to_type(type_node)
  }
}

///|
fn cst_to_type(node : @seam.CstNode) -> @typecheck.Type? {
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

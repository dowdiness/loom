// Zero-cost unboxed green-tree typed views over `@seam.CstNode`.
//
// Each view is a single-field tuple struct (`struct FooCst(@seam.CstNode)`),
// which MoonBit guarantees to unbox with zero heap overhead. These views are
// the single source of truth for position-independent structural extraction
// across `dowdiness/lambda` (`term_convert`, `typecheck`, and tests).

///|
fn token_to_bop(kind : @seam.RawKind) -> @ast.Bop? {
  match SyntaxKind::from_raw(kind) {
    PlusToken => Some(@ast.Bop::Plus)
    MinusToken => Some(@ast.Bop::Minus)
    _ => None
  }
}

// ─── TypeAnnotCst ────────────────────────────────────────────────────────────

///|
pub struct TypeAnnotCst(@seam.CstNode)

///|
pub fn TypeAnnotCst::cast(n : @seam.CstNode) -> TypeAnnotCst? {
  if SyntaxKind::from_raw(n.kind()) == TypeAnnot {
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
/// The inner type expression node (`TypeInt`, `TypeUnit`, `TypeArrow`, ...).
pub fn TypeAnnotCst::type_node(self : TypeAnnotCst) -> @seam.CstNode? {
  self.0.first_child()
}

// ─── ParamListCst ────────────────────────────────────────────────────────────

///|
pub struct ParamListCst(@seam.CstNode)

///|
pub fn ParamListCst::cast(n : @seam.CstNode) -> ParamListCst? {
  if SyntaxKind::from_raw(n.kind()) == ParamList {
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
  self.0.tokens_of(IdentToken).map(t => t.text().to_owned()).to_array()
}

///|
/// Parameters in source order, each paired with its optional `TypeAnnotCst`.
pub fn ParamListCst::params(
  self : ParamListCst,
) -> Array[(String, TypeAnnotCst?)] {
  let result : Array[(String, TypeAnnotCst?)] = []
  let mut pending_name : String? = None
  let mut pending_annot : TypeAnnotCst? = None
  for elem in self.0.elements() {
    match elem {
      @seam.CstElement::Token(t) =>
        match SyntaxKind::from_raw(t.kind()) {
          IdentToken => {
            if pending_name is Some(nm) {
              result.push((nm, pending_annot))
              pending_annot = None
            }
            pending_name = Some(t.text().to_owned())
          }
          CommaToken | RightParenToken =>
            if pending_name is Some(nm) {
              result.push((nm, pending_annot))
              pending_name = None
              pending_annot = None
            }
          _ => ()
        }
      @seam.CstElement::Node(node) =>
        if TypeAnnotCst::cast(node) is Some(annot) {
          pending_annot = Some(annot)
        }
    }
  }
  if pending_name is Some(nm) {
    result.push((nm, pending_annot))
  }
  result
}

// ─── LambdaExprCst ───────────────────────────────────────────────────────────

///|
pub struct LambdaExprCst(@seam.CstNode)

///|
pub fn LambdaExprCst::cast(n : @seam.CstNode) -> LambdaExprCst? {
  if SyntaxKind::from_raw(n.kind()) == LambdaExpr {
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
pub fn LambdaExprCst::param_list(self : LambdaExprCst) -> ParamListCst? {
  self.0.child(ParamList).map(n => ParamListCst(n))
}

///|
/// All bound parameter names in source order.
pub fn LambdaExprCst::params(self : LambdaExprCst) -> Array[String] {
  self.param_list().map_or([], ParamListCst::names)
}

///|
/// The `LambdaBody` wrapper node, if present.
pub fn LambdaExprCst::body(self : LambdaExprCst) -> @seam.CstNode? {
  self.0.child(LambdaBody)
}

// ─── LetDefCst ───────────────────────────────────────────────────────────────

///|
pub struct LetDefCst(@seam.CstNode)

///|
pub fn LetDefCst::cast(n : @seam.CstNode) -> LetDefCst? {
  if SyntaxKind::from_raw(n.kind()) == LetDef {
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
/// The binding name token, if present.
pub fn LetDefCst::name_token(self : LetDefCst) -> @seam.CstToken? {
  self.0.token(IdentToken)
}

///|
/// The binding name (empty string if missing due to error recovery).
pub fn LetDefCst::name(self : LetDefCst) -> String {
  self.name_token().map_or("", t => t.text().to_owned())
}

///|
/// The parameter list for `fn f(...)` definitions, if present.
pub fn LetDefCst::param_list(self : LetDefCst) -> ParamListCst? {
  self.0.children_of(ParamList).last().map(n => ParamListCst(n))
}

///|
/// Parameter names from the ParamList, or empty for value bindings.
pub fn LetDefCst::params(self : LetDefCst) -> Array[String] {
  self.param_list().map_or([], ParamListCst::names)
}

///|
/// Initializer expression (first child skipping ParamList).
pub fn LetDefCst::init(self : LetDefCst) -> @seam.CstNode? {
  self.0
  .children()
  .find_first(child => SyntaxKind::from_raw(child.kind()) != ParamList)
}

// ─── AppExprCst ──────────────────────────────────────────────────────────────

///|
pub struct AppExprCst(@seam.CstNode)

///|
pub fn AppExprCst::cast(n : @seam.CstNode) -> AppExprCst? {
  if SyntaxKind::from_raw(n.kind()) == AppExpr {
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
pub fn AppExprCst::args(self : AppExprCst) -> Iter[@seam.CstNode] {
  self.0.children().drop(1)
}

// ─── BinaryExprCst ───────────────────────────────────────────────────────────

///|
pub struct BinaryExprCst(@seam.CstNode)

///|
pub fn BinaryExprCst::cast(n : @seam.CstNode) -> BinaryExprCst? {
  if SyntaxKind::from_raw(n.kind()) == BinaryExpr {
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
pub fn BinaryExprCst::operands(self : BinaryExprCst) -> Iter[@seam.CstNode] {
  self.0.children()
}

///|
pub fn BinaryExprCst::ops(self : BinaryExprCst) -> Iter[@ast.Bop] {
  self.0.direct_tokens().filter_map(t => token_to_bop(t.kind()))
}

// ─── IfExprCst ───────────────────────────────────────────────────────────────

///|
pub struct IfExprCst(@seam.CstNode)

///|
pub fn IfExprCst::cast(n : @seam.CstNode) -> IfExprCst? {
  if SyntaxKind::from_raw(n.kind()) == IfExpr {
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
  self.0.child(IfCondition)
}

///|
pub fn IfExprCst::then_branch(self : IfExprCst) -> @seam.CstNode? {
  self.0.child(IfThen)
}

///|
pub fn IfExprCst::else_branch(self : IfExprCst) -> @seam.CstNode? {
  self.0.child(IfElse)
}

// ─── ParenExprCst ────────────────────────────────────────────────────────────

///|
pub struct ParenExprCst(@seam.CstNode)

///|
pub fn ParenExprCst::cast(n : @seam.CstNode) -> ParenExprCst? {
  if SyntaxKind::from_raw(n.kind()) == ParenExpr {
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
  self.0.first_child()
}

// ─── IntLiteralCst ───────────────────────────────────────────────────────────

///|
pub struct IntLiteralCst(@seam.CstNode)

///|
pub fn IntLiteralCst::cast(n : @seam.CstNode) -> IntLiteralCst? {
  if SyntaxKind::from_raw(n.kind()) == IntLiteral {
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
/// Parse and return the integer value. Returns None if the token is missing
/// or overflows `Int32`.
pub fn IntLiteralCst::value(self : IntLiteralCst) -> Int32? {
  match self.0.token(IntToken) {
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
  if SyntaxKind::from_raw(n.kind()) == VarRef {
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
pub fn VarRefCst::name_token(self : VarRefCst) -> @seam.CstToken? {
  self.0.token(IdentToken)
}

///|
pub fn VarRefCst::name(self : VarRefCst) -> String {
  self.name_token().map_or("", t => t.text().to_owned())
}

// ─── BlockExprCst ────────────────────────────────────────────────────────────

///|
pub struct BlockExprCst(@seam.CstNode)

///|
pub fn BlockExprCst::cast(n : @seam.CstNode) -> BlockExprCst? {
  if SyntaxKind::from_raw(n.kind()) == BlockExpr {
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
  self.0
  .children()
  .find_first(child => SyntaxKind::from_raw(child.kind()) != LetDef)
}

///|
/// Whether a block node was opened but has neither content nor a closing
/// brace. It has no value yet, unlike `{}`, whose missing body is Unit.
pub fn is_unclosed_empty_block(node : @seam.CstNode) -> Bool {
  node.first_child() is None &&
  !node
  .direct_tokens()
  .any(token => SyntaxKind::from_raw(token.kind()) == RBraceToken)
}

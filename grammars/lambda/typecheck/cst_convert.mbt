// cst_convert.mbt — Green CstNode → Type and TypedTerm conversion via `@syntax.*Cst`.
//
// Two public entry points:
//   type_of_node(n)    — converts a type-position subtree to Type
//   convert_from_cst(n) — converts an expression subtree to TypedTerm,
//                         preserving lambda type annotations that the
//                         Term-based convert() cannot (always emits None).

///|
/// True when the green subtree rooted at `n` contains any ErrorNode or
/// ErrorToken (the parser's two error-recovery markers).
fn cst_has_errors(n : @seam.CstNode) -> Bool {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.ErrorNode {
    return true
  }
  for elem in n.elements() {
    match elem {
      @seam.CstElement::Token(t) =>
        if @syntax.SyntaxKind::from_raw(t.kind()) == @syntax.ErrorToken {
          return true
        }
      @seam.CstElement::Node(child) => if cst_has_errors(child) { return true }
    }
  }
  false
}

///|
/// Convert a green type-position CST subtree into a `Type`.
/// Returns `TError` for unrecognized kinds or any subtree containing an
/// ErrorNode or ErrorToken.
fn type_of_cst(n : @seam.CstNode) -> Type {
  if cst_has_errors(n) {
    return TError
  }
  match @syntax.SyntaxKind::from_raw(n.kind()) {
    TypeInt => TInt
    TypeUnit => TUnit
    TypeArrow =>
      match (n.nth_child(0), n.nth_child(1)) {
        (Some(lhs), Some(rhs)) => TArrow(type_of_cst(lhs), type_of_cst(rhs))
        _ => TError
      }
    _ => TError
  }
}

///|
/// Convert a type-position CST subtree into a `Type`.
pub fn type_of_node(n : @seam.SyntaxNode) -> Type {
  type_of_cst(n.cst_node())
}

///|
/// Convert a CST SyntaxNode into a TypedTerm.
/// Preserves lambda type annotations (which Term-based convert() cannot).
pub fn convert_from_cst(n : @seam.SyntaxNode) -> TypedTerm {
  convert_cst(n.cst_node())
}

///|
fn convert_cst(n : @seam.CstNode) -> TypedTerm {
  match @syntax.SyntaxKind::from_raw(n.kind()) {
    @syntax.SourceFile => convert_source_file(n)
    @syntax.IntLiteral =>
      TypedTerm::Int(
        @syntax.IntLiteralCst::cast(n).unwrap().value().unwrap_or(0),
      )
    @syntax.VarRef =>
      match @syntax.VarRefCst::cast(n).unwrap().name_token() {
        Some(t) => TypedTerm::Var(t.text().to_owned())
        None => TypedTerm::Error("malformed variable reference: missing name")
      }
    @syntax.HoleLiteral => TypedTerm::Hole(0)
    @syntax.ErrorNode => TypedTerm::Error("error node")
    @syntax.LambdaExpr =>
      convert_lambda(@syntax.LambdaExprCst::cast(n).unwrap())
    @syntax.AppExpr => {
      let app = @syntax.AppExprCst::cast(n).unwrap()
      match app.func() {
        None => TypedTerm::Error("missing function in application")
        Some(func_node) =>
          app
          .args()
          .fold(init=convert_cst(func_node), (result, arg) => {
            TypedTerm::App(result, convert_cst(arg))
          })
      }
    }
    @syntax.BinaryExpr => {
      let bin = @syntax.BinaryExprCst::cast(n).unwrap()
      let children = bin.operands().to_array()
      let ops = bin.ops().to_array()
      match children {
        [first, _, ..] => {
          let expected_ops = children.length() - 1
          if ops.length() < expected_ops {
            TypedTerm::Error("missing binary operator")
          } else if ops.length() > expected_ops {
            TypedTerm::Error("excess binary operator(s)")
          } else {
            children
            .iter()
            .drop(1)
            .zip(ops.iter())
            .fold(init=convert_cst(first), (result, pair) => {
              TypedTerm::Bop(pair.1, result, convert_cst(pair.0))
            })
          }
        }
        [only] => convert_cst(only)
        [] => TypedTerm::Error("empty BinaryExpr")
      }
    }
    @syntax.IfExpr => {
      let if_expr = @syntax.IfExprCst::cast(n).unwrap()
      let cond = if_expr
        .condition()
        .map_or(TypedTerm::Error("missing if condition"), convert_cst)
      let then_ = if_expr
        .then_branch()
        .map_or(TypedTerm::Error("missing then branch"), convert_cst)
      let else_ = if_expr
        .else_branch()
        .map_or(TypedTerm::Error("missing else branch"), convert_cst)
      TypedTerm::If(cond, then_, else_)
    }
    @syntax.ParenExpr =>
      @syntax.ParenExprCst::cast(n)
      .unwrap()
      .inner()
      .map_or(TypedTerm::Error("empty parentheses"), convert_cst)
    @syntax.BlockExpr => convert_block_expr(n)
    @syntax.IfCondition
    | @syntax.IfThen
    | @syntax.IfElse
    | @syntax.LambdaBody =>
      match n.first_child() {
        Some(child) => convert_cst(child)
        None => TypedTerm::Error("empty wrapper node")
      }
    _ => TypedTerm::Error("unhandled CST kind")
  }
}

///|
fn resolve_annot(annot : @syntax.TypeAnnotCst?) -> Type? {
  annot.map(a => {
    match a.type_node() {
      Some(c) => type_of_cst(c)
      None => TError
    }
  })
}

///|
/// LambdaExpr → TypedTerm::Lam, with explicit detection of the parser's
/// error-recovery placeholder for a missing parameter name.
fn convert_lambda(lam : @syntax.LambdaExprCst) -> TypedTerm {
  let body = match lam.body() {
    Some(b) => convert_function_body(b)
    None => TypedTerm::Error("missing lambda body")
  }
  match lam.param_list() {
    Some(param_list) => {
      let params = param_list.params()
      if params.is_empty() || cst_has_errors(param_list.cst_node()) {
        TypedTerm::Error("malformed lambda: missing parameter name")
      } else {
        params.rev_fold(init=body, (result, param) => {
          let (name, annot) = param
          TypedTerm::Lam(name, resolve_annot(annot), result)
        })
      }
    }
    None => TypedTerm::Error("malformed lambda: missing parameter name")
  }
}

///|
/// Collect LetDef entries and trailing expression from a node's children.
/// Shared by SourceFile and BlockExpr conversion.
///
/// If multiple non-LetDef children appear, only the first becomes the body;
/// subsequent ones are inspected for error markers and, if any are present,
/// the body is rewritten as `TypedTerm::Error` so the typechecker surfaces a
/// diagnostic instead of silently dropping the trailing junk.
fn collect_typed_defs_and_body(
  node : @seam.CstNode,
) -> (Array[(String, TypedTerm)], TypedTerm?) {
  let defs : Array[(String, TypedTerm)] = []
  let mut body : TypedTerm? = None
  let mut trailing_error = false
  for child in node.children() {
    match @syntax.LetDefCst::cast(child) {
      Some(def) => defs.push(convert_let_def_entry(def))
      None =>
        if body is None {
          body = Some(convert_cst(child))
        } else if cst_has_errors(child) {
          trailing_error = true
        }
    }
  }
  let final_body = if trailing_error {
    Some(TypedTerm::Error("trailing junk after expression"))
  } else {
    body
  }
  (defs, final_body)
}

///|
/// Handle a SourceFile: collect LetDef entries and trailing expression,
/// building a Module when defs are present. An empty source file is legal
/// (produces `Unit`).
fn convert_source_file(n : @seam.CstNode) -> TypedTerm {
  let (defs, body_opt) = collect_typed_defs_and_body(n)
  let body = body_opt.unwrap_or(TypedTerm::Unit)
  if defs.is_empty() {
    body
  } else {
    TypedTerm::Module(ReadOnlyArray::from_array(defs), body)
  }
}

///|
/// Handle a BlockExpr: same collection as SourceFile, but an empty block
/// `{}` is not legal lambda-calculus syntax.
fn convert_block_expr(n : @seam.CstNode) -> TypedTerm {
  let (defs, body_opt) = collect_typed_defs_and_body(n)
  match body_opt {
    None =>
      if defs.is_empty() {
        TypedTerm::Error("empty block")
      } else {
        TypedTerm::Module(ReadOnlyArray::from_array(defs), TypedTerm::Unit)
      }
    Some(body) =>
      if defs.is_empty() {
        body
      } else {
        TypedTerm::Module(ReadOnlyArray::from_array(defs), body)
      }
  }
}

///|
/// Convert brace-delimited function/arrow bodies without adding a Module
/// wrapper around a plain expression body.
fn convert_function_body(n : @seam.CstNode) -> TypedTerm {
  if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.BlockExpr {
    convert_block_expr(n)
  } else {
    convert_cst(n)
  }
}

///|
/// Convert a LetDef green view to (name, TypedTerm) pair.
/// Handles both value form (`let a = 1`) and param-list form
/// (`fn f(x : Int) { x }`).
fn convert_let_def_entry(def : @syntax.LetDefCst) -> (String, TypedTerm) {
  match def.name_token() {
    None => ("", TypedTerm::Error("malformed let definition: missing name"))
    Some(t) => {
      let name = t.text().to_owned()
      let init_term = match def.init() {
        Some(e) => convert_function_body(e)
        None => TypedTerm::Error("missing LetDef init")
      }
      let body = match def.param_list() {
        None => init_term
        Some(pl) =>
          if cst_has_errors(pl.cst_node()) {
            TypedTerm::Error("malformed param list")
          } else {
            pl
            .params()
            .rev_fold(init=init_term, (body, param) => {
              let (nm, ann) = param
              TypedTerm::Lam(nm, resolve_annot(ann), body)
            })
          }
      }
      (name, body)
    }
  }
}

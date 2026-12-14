// term_convert.mbt — Green CstNode → Term conversion via unboxed `@syntax.*Cst` views.

///|
/// Convert a LetDef green view to (name, term) pair.
/// Applies ParamList desugaring: right-folds params into nested Lam.
fn convert_let_def(
  def : @syntax.LetDefCst,
  recurse : (@seam.CstNode) -> @ast.Term,
) -> (@ast.VarName, @ast.Term) {
  let init = match def.init() {
    Some(expr_node) => convert_function_body(expr_node, recurse)
    None => @ast.Term::Error("missing LetDef init")
  }
  let body = def
    .params()
    .rev_fold(init~, (body, param) => @ast.Term::Lam(param, body))
  (def.name(), body)
}

///|
/// Collect LetDef children and trailing expression from a node.
/// Used by both SourceFile and BlockExpr conversion.
fn collect_defs_and_body(
  node : @seam.CstNode,
  recurse : (@seam.CstNode) -> @ast.Term,
) -> (Array[(@ast.VarName, @ast.Term)], @ast.Term) {
  let defs : Array[(@ast.VarName, @ast.Term)] = []
  let mut final_term : @ast.Term? = None
  for child in node.children() {
    match @syntax.LetDefCst::cast(child) {
      Some(def) => defs.push(convert_let_def(def, recurse))
      None => if final_term is None { final_term = Some(recurse(child)) }
    }
  }
  (defs, final_term.unwrap_or(@ast.Term::Unit))
}

///|
/// Convert a brace-delimited function/arrow body without wrapping a plain
/// expression body in a Module. Nested definitions are still preserved as a
/// Module because they change body scope.
fn convert_function_body(
  node : @seam.CstNode,
  recurse : (@seam.CstNode) -> @ast.Term,
) -> @ast.Term {
  if @syntax.SyntaxKind::from_raw(node.kind()) == @syntax.BlockExpr {
    let (defs, final_term) = collect_defs_and_body(node, recurse)
    if defs.is_empty() && final_term == @ast.Term::Unit {
      @ast.Term::Error("empty block")
    } else if defs.is_empty() {
      final_term
    } else {
      @ast.Term::Module(ReadOnlyArray::from_array(defs), final_term)
    }
  } else {
    recurse(node)
  }
}

///|
/// Algebra for CstFold: per-node conversion with framework-managed recursion.
/// Handles both SourceFile (LetDef* Expression?) and single expressions.
pub fn lambda_fold_node(
  node : @seam.CstNode,
  recurse : (@seam.CstNode) -> @ast.Term,
) -> @ast.Term {
  match @syntax.SyntaxKind::from_raw(node.kind()) {
    @syntax.SourceFile => {
      let (defs, final_term) = collect_defs_and_body(node, recurse)
      if defs.is_empty() {
        final_term
      } else {
        @ast.Term::Module(ReadOnlyArray::from_array(defs), final_term)
      }
    }
    _ => fold_node_inner(node, recurse)
  }
}

///|
fn fold_node_inner(
  node : @seam.CstNode,
  recurse : (@seam.CstNode) -> @ast.Term,
) -> @ast.Term {
  match @syntax.SyntaxKind::from_raw(node.kind()) {
    @syntax.IntLiteral =>
      match @syntax.IntLiteralCst::cast(node).unwrap().value() {
        Some(n) => @ast.Term::Int(n)
        None => @ast.Term::Error("invalid integer literal")
      }
    @syntax.VarRef =>
      @ast.Term::Var(@syntax.VarRefCst::cast(node).unwrap().name())
    @syntax.LambdaExpr => {
      let lam = @syntax.LambdaExprCst::cast(node).unwrap()
      let body = lam
        .body()
        .map_or(@ast.Term::Error("missing lambda body"), expr_node => {
          convert_function_body(expr_node, recurse)
        })
      let params = lam.params()
      if params.is_empty() {
        @ast.Term::Error("missing lambda parameter")
      } else {
        params.rev_fold(init=body, (result, param) => {
          @ast.Term::Lam(param, result)
        })
      }
    }
    @syntax.AppExpr => {
      let app = @syntax.AppExprCst::cast(node).unwrap()
      match app.func() {
        None => @ast.Term::Error("missing function in application")
        Some(func) =>
          app
          .args()
          .fold(init=recurse(func), (acc, arg) => {
            @ast.Term::App(acc, recurse(arg))
          })
      }
    }
    @syntax.BinaryExpr => {
      let bin = @syntax.BinaryExprCst::cast(node).unwrap()
      let children = bin.operands().to_array()
      let ops = bin.ops().to_array()
      match children {
        [first, _, ..] => {
          // Recovery or hand-built CSTs can leave operator and operand counts
          // unbalanced in either direction. Fold only after exact balance is
          // confirmed so we neither synthesize nor silently drop operators.
          let expected_ops = children.length() - 1
          if ops.length() < expected_ops {
            @ast.Term::Error("missing binary operator")
          } else if ops.length() > expected_ops {
            @ast.Term::Error("excess binary operator(s)")
          } else {
            children
            .iter()
            .drop(1)
            .zip(ops.iter())
            .fold(init=recurse(first), (result, pair) => {
              @ast.Term::Bop(pair.1, result, recurse(pair.0))
            })
          }
        }
        [only] => recurse(only)
        [] => @ast.Term::Error("empty BinaryExpr")
      }
    }
    @syntax.IfExpr => {
      let if_expr = @syntax.IfExprCst::cast(node).unwrap()
      let cond = if_expr
        .condition()
        .map_or(@ast.Term::Error("missing if condition"), recurse)
      let then_ = if_expr
        .then_branch()
        .map_or(@ast.Term::Error("missing then branch"), recurse)
      let else_ = if_expr
        .else_branch()
        .map_or(@ast.Term::Error("missing else branch"), recurse)
      @ast.Term::If(cond, then_, else_)
    }
    @syntax.ParenExpr =>
      @syntax.ParenExprCst::cast(node)
      .unwrap()
      .inner()
      .map_or(@ast.Term::Error("empty parentheses"), recurse)
    @syntax.BlockExpr => {
      let (defs, final_term) = collect_defs_and_body(node, recurse)
      if defs.is_empty() && final_term == @ast.Term::Unit {
        @ast.Term::Error("empty block")
      } else {
        @ast.Term::Module(ReadOnlyArray::from_array(defs), final_term)
      }
    }
    @syntax.HoleLiteral => @ast.Term::Hole(0)
    @syntax.ErrorNode => @ast.Term::Error("ErrorNode")
    @syntax.IfCondition
    | @syntax.IfThen
    | @syntax.IfElse
    | @syntax.LambdaBody =>
      match node.first_child() {
        Some(child) => recurse(child)
        None => @ast.Term::Error("empty wrapper node")
      }
    _ =>
      @ast.Term::Error(
        "unknown node kind: " +
        @syntax.SyntaxKind::from_raw(node.kind()).to_string(),
      )
  }
}

///|
/// Convenience wrapper: convert a SyntaxNode to Term without caching.
/// Delegates to lambda_fold_node on the underlying green CstNode.
/// Used by tests that construct CSTs directly via parse_cst.
pub fn syntax_node_to_term(root : @seam.SyntaxNode) -> @ast.Term {
  fn lower(node : @seam.CstNode) -> @ast.Term {
    lambda_fold_node(node, lower)
  }
  lower(root.cst_node())
}

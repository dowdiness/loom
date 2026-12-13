// term_convert.mbt — Green CstNode → Term conversion.

///|
fn cst_param_names_from_param_list(node : @seam.CstNode) -> Array[String] {
  node
  .tokens()
  .iter()
  .filter_map(t => {
    if @syntax.SyntaxKind::from_raw(t.kind) == @syntax.IdentToken {
      Some(t.text().to_owned())
    } else {
      None
    }
  })
  .to_array()
}

///|
fn cst_ident_text(node : @seam.CstNode) -> String {
  node
  .direct_token_of_kind(@syntax.IdentToken.to_raw())
  .map_or("", t => t.text().to_owned())
}

///|
/// Convert a LetDef CST node to (name, term) pair.
/// Applies ParamList desugaring: right-folds params into nested Lam.
fn convert_let_def(
  node : @seam.CstNode,
  recurse : (@seam.CstNode) -> @ast.Term,
) -> (@ast.VarName, @ast.Term) {
  let init_node = node
    .child_nodes()
    .iter()
    .find_first(child => {
      @syntax.SyntaxKind::from_raw(child.kind()) != @syntax.ParamList
    })
  let init = match init_node {
    Some(expr_node) => convert_function_body(expr_node, recurse)
    None => @ast.Term::Error("missing LetDef init")
  }
  let params = match node.direct_child_of_kind(@syntax.ParamList.to_raw()) {
    None => []
    Some(param_list) => cst_param_names_from_param_list(param_list)
  }
  let body = params.rev_fold(init~, (body, param) => @ast.Term::Lam(param, body))
  (cst_ident_text(node), body)
}

///|
/// Collect LetDef children and trailing expression from a node.
/// Used by both SourceFile and BlockExpr conversion.
fn collect_defs_and_body(
  node : @seam.CstNode,
  recurse : (@seam.CstNode) -> @ast.Term,
) -> (Array[(@ast.VarName, @ast.Term)], @ast.Term) {
  let children = node.child_nodes()
  let defs = children
    .iter()
    .filter_map(child => {
      match @syntax.SyntaxKind::from_raw(child.kind()) {
        @syntax.LetDef => Some(convert_let_def(child, recurse))
        _ => None
      }
    })
    .to_array()
  let final_term = children
    .iter()
    .find_first(child => {
      @syntax.SyntaxKind::from_raw(child.kind()) != @syntax.LetDef
    })
    .map_or(@ast.Term::Unit, recurse)
  (defs, final_term)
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
      match node.direct_token_of_kind(@syntax.IntToken.to_raw()) {
        Some(t) => {
          let n = @string.parse_int(t.text()) catch {
            _ => return @ast.Term::Error("invalid integer literal")
          }
          @ast.Term::Int(n)
        }
        None => @ast.Term::Error("invalid integer literal")
      }
    @syntax.VarRef => @ast.Term::Var(cst_ident_text(node))
    @syntax.LambdaExpr => {
      let body_node = node
        .child_nodes()
        .iter()
        .find_first(child => {
          let kind = @syntax.SyntaxKind::from_raw(child.kind())
          kind != @syntax.ParamList && kind != @syntax.TypeAnnot
        })
      let body = body_node.map_or(@ast.Term::Error("missing lambda body"), expr_node => {
        convert_function_body(expr_node, recurse)
      })
      let params = match node.direct_child_of_kind(@syntax.ParamList.to_raw()) {
        Some(param_list) => cst_param_names_from_param_list(param_list)
        None =>
          match cst_ident_text(node) {
            "" => []
            param => [param]
          }
      }
      if params.is_empty() {
        @ast.Term::Error("missing lambda parameter")
      } else {
        params.rev_fold(init=body, (result, param) => {
          @ast.Term::Lam(param, result)
        })
      }
    }
    @syntax.AppExpr =>
      match node.child_nodes() {
        [] => @ast.Term::Error("missing function in application")
        [func_node, .. args] =>
          args
          .iter()
          .fold(init=recurse(func_node), (result, arg) => {
            @ast.Term::App(result, recurse(arg))
          })
      }
    @syntax.BinaryExpr => {
      let (children, all_tokens) = node.nodes_and_tokens()
      let ops = all_tokens
        .iter()
        .filter_map(t => {
          if t.kind == @syntax.PlusToken.to_raw() {
            Some(@ast.Bop::Plus)
          } else if t.kind == @syntax.MinusToken.to_raw() {
            Some(@ast.Bop::Minus)
          } else {
            None
          }
        })
        .to_array()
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
      let cond = node
        .nth_child_node(0)
        .map_or(@ast.Term::Error("missing if condition"), recurse)
      let then_ = node
        .nth_child_node(1)
        .map_or(@ast.Term::Error("missing then branch"), recurse)
      let else_ = node
        .nth_child_node(2)
        .map_or(@ast.Term::Error("missing else branch"), recurse)
      @ast.Term::If(cond, then_, else_)
    }
    @syntax.ParenExpr =>
      node
      .first_child_node()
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
      match node.first_child_node() {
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

///|
// Tests for zero-cost unboxed green-tree typed views (`@syntax.*Cst`).

///|
fn cst_views_test_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-cst-views-test")
}

///|
test "ParamListCst: cast, names, and typed params" {
  let (cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "(x : Int, y, f : Int -> Unit) => x",
  )
  let lam = cst.first_child().unwrap()
  let param_list = lam.child_of_kind(@syntax.ParamList).unwrap()
  let view = @syntax.ParamListCst::cast(param_list).unwrap()
  inspect(view.cst_node() == param_list, content="true")
  debug_inspect(view.names(), content="[\"x\", \"y\", \"f\"]")
  let typed = view.params()
  inspect(typed.length(), content="3")
  inspect(typed[0].0, content="x")
  debug_inspect(
    typed[0].1
    .bind(@syntax.TypeAnnotCst::type_node)
    .map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(TypeInt)",
  )
  inspect(typed[1].0, content="y")
  inspect(typed[1].1 is None, content="true")
  inspect(typed[2].0, content="f")
  debug_inspect(
    typed[2].1
    .bind(@syntax.TypeAnnotCst::type_node)
    .map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(TypeArrow)",
  )
  inspect(@syntax.ParamListCst::cast(lam) is None, content="true")
}

///|
test "LambdaExprCst: param_list, params, body" {
  let (cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "(x, y) => x + y",
  )
  let node = cst.first_child().unwrap()
  let lam = @syntax.LambdaExprCst::cast(node).unwrap()
  inspect(lam.cst_node() == node, content="true")
  inspect(lam.param_list() is Some(_), content="true")
  debug_inspect(lam.params(), content="[\"x\", \"y\"]")
  debug_inspect(
    lam.body().map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(LambdaBody)",
  )

  let (int_cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "1")
  inspect(
    @syntax.LambdaExprCst::cast(int_cst.first_child().unwrap()) is None,
    content="true",
  )
}

///|
test "LetDefCst: value binding and function binding with params" {
  let (val_cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "let x = 42")
  let val_def = @syntax.LetDefCst::cast(val_cst.first_child().unwrap()).unwrap()
  inspect(val_def.name(), content="x")
  inspect(val_def.param_list() is None, content="true")
  inspect(val_def.params().is_empty(), content="true")
  debug_inspect(
    val_def.init().map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(IntLiteral)",
  )

  let (fn_cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "fn add(a, b) { a + b }",
  )
  let fn_node = fn_cst.first_child().unwrap()
  let fn_def = @syntax.LetDefCst::cast(fn_node).unwrap()
  inspect(fn_def.cst_node() == fn_node, content="true")
  inspect(fn_def.name(), content="add")
  inspect(fn_def.param_list() is Some(_), content="true")
  debug_inspect(fn_def.params(), content="[\"a\", \"b\"]")
  debug_inspect(
    fn_def.init().map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(BlockExpr)",
  )
}

///|
test "AppExprCst: func and args" {
  let (cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "f x y z")
  let node = cst.first_child().unwrap()
  let app = @syntax.AppExprCst::cast(node).unwrap()
  inspect(app.cst_node() == node, content="true")
  inspect(
    @syntax.VarRefCst::cast(app.func().unwrap()).unwrap().name(),
    content="f",
  )
  let arg_names = app
    .args()
    .map(n => @syntax.VarRefCst::cast(n).unwrap().name())
    .to_array()
  debug_inspect(arg_names, content="[\"x\", \"y\", \"z\"]")
  inspect(@syntax.AppExprCst::cast(app.func().unwrap()) is None, content="true")
}

///|
test "BinaryExprCst: operands and ops" {
  let (cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "a + b - c")
  let node = cst.first_child().unwrap()
  let bin = @syntax.BinaryExprCst::cast(node).unwrap()
  inspect(bin.cst_node() == node, content="true")
  let names = bin
    .operands()
    .map(n => @syntax.VarRefCst::cast(n).unwrap().name())
    .to_array()
  debug_inspect(names, content="[\"a\", \"b\", \"c\"]")
  debug_inspect(bin.ops().to_array(), content="[Plus, Minus]")
}

///|
test "IfExprCst: kind-based condition, then_branch, else_branch" {
  let (cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "if 1 then 2 else 3",
  )
  let node = cst.first_child().unwrap()
  let if_view = @syntax.IfExprCst::cast(node).unwrap()
  inspect(if_view.cst_node() == node, content="true")
  debug_inspect(
    if_view.condition().map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(IfCondition)",
  )
  debug_inspect(
    if_view.then_branch().map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(IfThen)",
  )
  debug_inspect(
    if_view.else_branch().map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(IfElse)",
  )
  inspect(
    @syntax.IfExprCst::cast(if_view.condition().unwrap()) is None,
    content="true",
  )

  let (no_else_cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "if 1 then 2",
  )
  let no_else = @syntax.IfExprCst::cast(no_else_cst.first_child().unwrap()).unwrap()
  inspect(no_else.condition() is Some(_), content="true")
  inspect(no_else.then_branch() is Some(_), content="true")
  inspect(no_else.else_branch() is None, content="true")
}

///|
test "ParenExprCst, IntLiteralCst, VarRefCst" {
  let (cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "(42)")
  let paren_node = cst.first_child().unwrap()
  let paren = @syntax.ParenExprCst::cast(paren_node).unwrap()
  inspect(paren.cst_node() == paren_node, content="true")
  let int_node = paren.inner().unwrap()
  let int_lit = @syntax.IntLiteralCst::cast(int_node).unwrap()
  inspect(int_lit.cst_node() == int_node, content="true")
  debug_inspect(int_lit.value(), content="Some(42)")
  inspect(@syntax.VarRefCst::cast(int_node) is None, content="true")

  let (var_cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "alpha")
  let var_node = var_cst.first_child().unwrap()
  let var_ref = @syntax.VarRefCst::cast(var_node).unwrap()
  inspect(var_ref.cst_node() == var_node, content="true")
  inspect(var_ref.name(), content="alpha")
  inspect(@syntax.IntLiteralCst::cast(var_node) is None, content="true")
}

///|
test "BlockExprCst: defs and body" {
  let (cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "{ let x = 1; let y = 2; x + y }",
  )
  let block_node = cst.first_child().unwrap()
  let block = @syntax.BlockExprCst::cast(block_node).unwrap()
  inspect(block.cst_node() == block_node, content="true")
  let def_names = block.defs().map(d => d.name()).to_array()
  debug_inspect(def_names, content="[\"x\", \"y\"]")
  debug_inspect(
    block.body().map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(BinaryExpr)",
  )

  let (defs_only_cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "{ let x = 1; }",
  )
  let defs_only = @syntax.BlockExprCst::cast(
    defs_only_cst.first_child().unwrap(),
  ).unwrap()
  inspect(defs_only.defs().count(), content="1")
  inspect(defs_only.body() is None, content="true")
}

///|
test "syntax_node_to_term: integer, lambda, and let binding" {
  let (int_cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "42")
  inspect(
    @lambda.syntax_node_to_term(@seam.SyntaxNode::from_cst(int_cst)),
    content="Int(42)",
  )
  let (lam_cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "(x) => x")
  inspect(
    @lambda.syntax_node_to_term(@seam.SyntaxNode::from_cst(lam_cst)),
    content="Lam(\"x\", Var(\"x\"))",
  )
  let (let_cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "let x = 1\nx",
  )
  inspect(
    @lambda.syntax_node_to_term(@seam.SyntaxNode::from_cst(let_cst)),
    content="Module(<ReadOnlyArray: [(\"x\", Int(1))]>, Var(\"x\"))",
  )
}

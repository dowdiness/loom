///|
// Focused contract tests for `@syntax.*Cst` green-tree views.

///|
fn cst_views_test_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-cst-views-test")
}

///|
test "ParamListCst::params pairs names with optional TypeAnnotCst" {
  let (cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "(x : Int, y, f : Int -> Unit) => x",
  )
  let lam = @syntax.LambdaExprCst::cast(cst.first_child().unwrap()).unwrap()
  inspect(@syntax.ParamListCst::cast(lam.cst_node()) is None, content="true")
  let pl = lam.param_list().unwrap()
  debug_inspect(pl.names(), content="[\"x\", \"y\", \"f\"]")
  let typed = pl.params()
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
}

///|
test "IfExprCst extracts branches by wrapper kind" {
  let (full_cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "if 1 then 2 else 3",
  )
  let full = @syntax.IfExprCst::cast(full_cst.first_child().unwrap()).unwrap()
  debug_inspect(
    full.condition().map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(IfCondition)",
  )
  debug_inspect(
    full.then_branch().map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(IfThen)",
  )
  debug_inspect(
    full.else_branch().map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(IfElse)",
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
test "BlockExprCst separates defs and optional trailing body" {
  let (cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "{ let x = 1; let y = 2; x + y }",
  )
  let block = @syntax.BlockExprCst::cast(cst.first_child().unwrap()).unwrap()
  debug_inspect(
    block.defs().map(d => d.name()).to_array(),
    content="[\"x\", \"y\"]",
  )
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
test "n-ary views: AppExprCst, BinaryExprCst, LetDefCst" {
  let (app_cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "f x y z")
  let app = @syntax.AppExprCst::cast(app_cst.first_child().unwrap()).unwrap()
  inspect(
    @syntax.VarRefCst::cast(app.func().unwrap()).unwrap().name(),
    content="f",
  )
  debug_inspect(
    app.args().map(n => @syntax.VarRefCst::cast(n).unwrap().name()).to_array(),
    content="[\"x\", \"y\", \"z\"]",
  )

  let (bin_cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "a + b - c")
  let bin = @syntax.BinaryExprCst::cast(bin_cst.first_child().unwrap()).unwrap()
  inspect(bin.operands().count(), content="3")
  debug_inspect(bin.ops().to_array(), content="[Plus, Minus]")

  let (fn_cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "fn add(a, b) { a + b }",
  )
  let fn_def = @syntax.LetDefCst::cast(fn_cst.first_child().unwrap()).unwrap()
  inspect(fn_def.name(), content="add")
  debug_inspect(fn_def.params(), content="[\"a\", \"b\"]")
  debug_inspect(
    fn_def.init().map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(BlockExpr)",
  )
}

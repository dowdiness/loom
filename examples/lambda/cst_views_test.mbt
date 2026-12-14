///|
// Tests for zero-cost unboxed green-tree typed views (`*Cst`) and parity with
// positioned `SyntaxNode` views (`*View`).

///|
fn cst_views_test_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-cst-views-test")
}

///|
test "ParamListCst: cast and names" {
  let (cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "(x, y, z) => x")
  let lam = cst.first_child().unwrap()
  let param_list = lam.child_of_kind(@syntax.ParamList).unwrap()
  let view = @lambda.ParamListCst::cast(param_list).unwrap()
  inspect(view.cst_node() == param_list, content="true")
  debug_inspect(view.names(), content="[\"x\", \"y\", \"z\"]")
  inspect(@lambda.ParamListCst::cast(lam) is None, content="true")
}

///|
test "LambdaExprCst: params, param, body, and parity with LambdaExprView" {
  let (cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "(x, y) => x + y",
  )
  let node = cst.first_child().unwrap()
  let green = @lambda.LambdaExprCst::cast(node).unwrap()
  inspect(green.cst_node() == node, content="true")
  inspect(green.param(), content="x")
  debug_inspect(green.params(), content="[\"x\", \"y\"]")
  debug_inspect(
    green.body().map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(LambdaBody)",
  )

  let syn = @seam.SyntaxNode::from_cst(cst).first_child().unwrap()
  let red = @lambda.LambdaExprView::cast(syn).unwrap()
  inspect(green.param() == red.param(), content="true")
  inspect(green.params() == red.params(), content="true")
  inspect(
    green.body().map(n => n.kind()) == red.body().map(n => n.kind()),
    content="true",
  )

  let (int_cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "1")
  inspect(
    @lambda.LambdaExprCst::cast(int_cst.first_child().unwrap()) is None,
    content="true",
  )
}

///|
test "LetDefCst: value binding and function binding with params" {
  let (val_cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "let x = 42")
  let val_def = @lambda.LetDefCst::cast(val_cst.first_child().unwrap()).unwrap()
  inspect(val_def.name(), content="x")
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
  let fn_def = @lambda.LetDefCst::cast(fn_node).unwrap()
  inspect(fn_def.cst_node() == fn_node, content="true")
  inspect(fn_def.name(), content="add")
  debug_inspect(fn_def.params(), content="[\"a\", \"b\"]")
  debug_inspect(
    fn_def.init().map(n => @syntax.SyntaxKind::from_raw(n.kind())),
    content="Some(BlockExpr)",
  )

  let red = @lambda.LetDefView::cast(
    @seam.SyntaxNode::from_cst(fn_cst).first_child().unwrap(),
  ).unwrap()
  inspect(fn_def.name() == red.name(), content="true")
  inspect(fn_def.params() == red.params(), content="true")
  inspect(
    fn_def.init().map(n => n.kind()) == red.init().map(n => n.kind()),
    content="true",
  )
}

///|
test "AppExprCst: func, arg, args" {
  let (cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "f x y z")
  let node = cst.first_child().unwrap()
  let app = @lambda.AppExprCst::cast(node).unwrap()
  inspect(app.cst_node() == node, content="true")
  inspect(
    @lambda.VarRefCst::cast(app.func().unwrap()).unwrap().name(),
    content="f",
  )
  inspect(
    @lambda.VarRefCst::cast(app.arg().unwrap()).unwrap().name(),
    content="x",
  )
  let arg_names = app
    .args()
    .map(n => @lambda.VarRefCst::cast(n).unwrap().name())
    .to_array()
  debug_inspect(arg_names, content="[\"x\", \"y\", \"z\"]")
  inspect(@lambda.AppExprCst::cast(app.func().unwrap()) is None, content="true")
}

///|
test "BinaryExprCst: lhs, rhs, operands, op, ops, and parity with BinaryExprView" {
  let (cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "a + b - c")
  let node = cst.first_child().unwrap()
  let bin = @lambda.BinaryExprCst::cast(node).unwrap()
  inspect(bin.cst_node() == node, content="true")
  inspect(
    @lambda.VarRefCst::cast(bin.lhs().unwrap()).unwrap().name(),
    content="a",
  )
  inspect(
    @lambda.VarRefCst::cast(bin.rhs().unwrap()).unwrap().name(),
    content="b",
  )
  inspect(bin.operands().count(), content="3")
  debug_inspect(bin.op(), content="Some(Plus)")
  debug_inspect(bin.ops().to_array(), content="[Plus, Minus]")

  let red = @lambda.BinaryExprView::cast(
    @seam.SyntaxNode::from_cst(cst).first_child().unwrap(),
  ).unwrap()
  inspect(bin.op() == red.op(), content="true")
  inspect(bin.ops().to_array() == red.ops(), content="true")
  inspect(bin.operands().count() == red.operands().length(), content="true")
}

///|
test "IfExprCst: condition, then_branch, else_branch" {
  let (cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "if 1 then 2 else 3",
  )
  let node = cst.first_child().unwrap()
  let if_view = @lambda.IfExprCst::cast(node).unwrap()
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
    @lambda.IfExprCst::cast(if_view.condition().unwrap()) is None,
    content="true",
  )
}

///|
test "ParenExprCst, IntLiteralCst, VarRefCst" {
  let (cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "(42)")
  let paren_node = cst.first_child().unwrap()
  let paren = @lambda.ParenExprCst::cast(paren_node).unwrap()
  inspect(paren.cst_node() == paren_node, content="true")
  let int_node = paren.inner().unwrap()
  let int_lit = @lambda.IntLiteralCst::cast(int_node).unwrap()
  inspect(int_lit.cst_node() == int_node, content="true")
  debug_inspect(int_lit.value(), content="Some(42)")
  inspect(@lambda.VarRefCst::cast(int_node) is None, content="true")

  let (var_cst, _) = @lambda.parse_cst(cst_views_test_source_id(), "alpha")
  let var_node = var_cst.first_child().unwrap()
  let var_ref = @lambda.VarRefCst::cast(var_node).unwrap()
  inspect(var_ref.cst_node() == var_node, content="true")
  inspect(var_ref.name(), content="alpha")
  inspect(@lambda.IntLiteralCst::cast(var_node) is None, content="true")
}

///|
test "BlockExprCst: defs and body" {
  let (cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "{ let x = 1; let y = 2; x + y }",
  )
  let block_node = cst.first_child().unwrap()
  let block = @lambda.BlockExprCst::cast(block_node).unwrap()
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
  let defs_only = @lambda.BlockExprCst::cast(
    defs_only_cst.first_child().unwrap(),
  ).unwrap()
  inspect(defs_only.defs().count(), content="1")
  inspect(defs_only.body() is None, content="true")
}

///|
test "TypeAnnotCst: to_type and parity with TypeAnnotView" {
  let (cst, _) = @lambda.parse_cst(
    cst_views_test_source_id(),
    "(f : Int -> Unit) => f",
  )
  let lam = cst.first_child().unwrap()
  let param_list = lam.child_of_kind(@syntax.ParamList).unwrap()
  let annot_node = param_list.child_of_kind(@syntax.TypeAnnot).unwrap()
  let green = @lambda.TypeAnnotCst::cast(annot_node).unwrap()
  inspect(green.cst_node() == annot_node, content="true")
  inspect(green.to_type().unwrap().to_string(), content="Int -> Unit")

  let syn_annot = @seam.SyntaxNode::from_cst(cst)
    .first_child()
    .unwrap()
    .child_of_kind(@syntax.ParamList)
    .unwrap()
    .child_of_kind(@syntax.TypeAnnot)
    .unwrap()
  let red = @lambda.TypeAnnotView::cast(syn_annot).unwrap()
  inspect(green.to_type() == red.to_type(), content="true")
  inspect(@lambda.TypeAnnotCst::cast(lam) is None, content="true")
}

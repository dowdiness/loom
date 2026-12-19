///|
test "TreeBuilder produces equal CST across Disabled, Tokens, and Full interning" {
  let policy = @seam.CstMetadataPolicy([@seam.RawKind(1)])
  let root_kind = @seam.RawKind(10)
  let expr_kind = @seam.RawKind(11)
  let ident_kind = @seam.RawKind(2)
  let ws_kind = @seam.RawKind(1)

  // Disabled
  let b1 = @seam.TreeBuilder(root_kind, policy~)
  b1.start_node(expr_kind)
  b1.token(ident_kind, "x")
  b1.token(ws_kind, " ")
  b1.token(ident_kind, "x")
  b1.finish_node()
  let expected = b1.finish()

  // Tokens interning
  let interner = @seam.Interner()
  let b2 = @seam.TreeBuilder(root_kind, policy~, interning=Tokens(interner))
  b2.start_node(expr_kind)
  b2.token(ident_kind, "x")
  b2.token(ws_kind, " ")
  b2.token(ident_kind, "x")
  b2.finish_node()
  let tree2 = b2.finish()
  assert_eq(tree2, expected)
  assert_eq(interner.size(), 2)

  // Full interning
  let interner3 = @seam.Interner()
  let node_interner = @seam.NodeInterner()
  let b3 = @seam.TreeBuilder(
    root_kind,
    policy~,
    interning=Full(interner3, node_interner),
  )
  b3.start_node(expr_kind)
  b3.token(ident_kind, "x")
  b3.finish_node()
  b3.start_node(expr_kind)
  b3.token(ident_kind, "x")
  b3.finish_node()
  let tree3 = b3.finish()
  assert_eq(tree3.elements().length(), 2)
  assert_eq(node_interner.size(), 2) // expr_kind + root_kind
}

///|
test "TreeBuilder supports synthetic zero-width tokens and subtree reuse" {
  let policy = @seam.CstMetadataPolicy([])
  let root_kind = @seam.RawKind(10)
  let item_kind = @seam.RawKind(11)
  let tok_kind = @seam.RawKind(2)
  let err_kind = @seam.RawKind(99)

  let interner = @seam.Interner()
  let b1 = @seam.TreeBuilder(root_kind, policy~, interning=Tokens(interner))
  b1.start_node(item_kind)
  b1.token(tok_kind, "abc")
  b1.synthetic_zero_width_token(err_kind)
  b1.finish_node()
  let tree1 = b1.finish()
  guard tree1.first_child() is Some(reusable) else {
    abort("expected child node")
  }

  let b2 = @seam.TreeBuilder(root_kind, policy~, interning=Tokens(interner))
  b2.reuse_node(reusable)
  let tree2 = b2.finish()
  assert_eq(tree2, tree1)
  guard tree2.first_child() is Some(reused) else {
    abort("expected reused child")
  }
  assert_true(physical_equal(reusable, reused))
}

///|
test "TreeBuilder reports unbalanced frames and policy mismatch" {
  let policy_a = @seam.CstMetadataPolicy([])
  let policy_b = @seam.CstMetadataPolicy([@seam.RawKind(1)])
  let root_kind = @seam.RawKind(10)

  // UnbalancedFinish
  let b1 = @seam.TreeBuilder(root_kind, policy=policy_a)
  let finish_err : Result[Unit, @seam.TreeBuilderError] = Ok(b1.finish_node()) catch {
    e => Err(e)
  }
  assert_eq(finish_err, Err(@seam.TreeBuilderError::UnbalancedFinish))

  // UnbalancedStart
  let b2 = @seam.TreeBuilder(root_kind, policy=policy_a)
  b2.start_node(@seam.RawKind(11))
  let start_err : Result[@seam.CstNode, @seam.TreeBuilderError] = Ok(
    b2.finish(),
  ) catch {
    e => Err(e)
  }
  assert_eq(
    start_err,
    Err(@seam.TreeBuilderError::UnbalancedStart(missing_finishes=1)),
  )

  // ReusePolicyMismatch
  let b_src = @seam.TreeBuilder(root_kind, policy=policy_b)
  b_src.start_node(@seam.RawKind(11))
  b_src.token(@seam.RawKind(2), "a")
  b_src.finish_node()
  guard b_src.finish().first_child() is Some(foreign_node) else {
    abort("expected child")
  }
  let b3 = @seam.TreeBuilder(root_kind, policy=policy_a)
  let reuse_err : Result[Unit, @seam.TreeBuilderError] = Ok(
    b3.reuse_node(foreign_node),
  ) catch {
    e => Err(e)
  }
  assert_eq(reuse_err, Err(@seam.TreeBuilderError::ReusePolicyMismatch))
}

///|
priv enum SampleKind {
  Root
  Expr
  Ident
}

///|
impl @seam.ToRawKind for SampleKind with fn to_raw(self) {
  match self {
    Root => @seam.RawKind(0)
    Expr => @seam.RawKind(1)
    Ident => @seam.RawKind(2)
  }
}

///|
test "TreeBuilder accepts any K : ToRawKind directly" {
  let builder = @seam.TreeBuilder(
    SampleKind::Root,
    policy=@seam.CstMetadataPolicy::unclassified(),
  )
  builder.start_node(SampleKind::Expr)
  builder.token(SampleKind::Ident, "foo")
  builder.finish_node()
  let root = builder.finish()
  assert_eq(root.kind(), @seam.RawKind(0))
  assert_eq(root.text_len(), 3)
  guard root.first_child() is Some(expr) else { abort("expected expr") }
  assert_eq(expr.kind(), @seam.RawKind(1))
}

///|
#derive(Eq, Debug)
priv suberror SampleBuildFailure {
  Aborted
}

///|
test "TreeBuilder::node frames children and returns body value" {
  let builder = @seam.TreeBuilder(
    SampleKind::Root,
    policy=@seam.CstMetadataPolicy::unclassified(),
  )
  let count = builder.node(SampleKind::Expr, () => {
    builder.token(SampleKind::Ident, "foo")
    builder.token(SampleKind::Ident, "bar")
    2
  })
  assert_eq(count, 2)
  let root = builder.finish()
  assert_eq(root.text(), "foobar")
  guard root.first_child() is Some(expr) else { abort("expected expr") }
  assert_eq(expr.kind(), @seam.RawKind(1))
  assert_eq(expr.token_count(), 2)
}

///|
test "TreeBuilder::node rolls back partial children and frames on error" {
  let builder = @seam.TreeBuilder(
    SampleKind::Root,
    policy=@seam.CstMetadataPolicy::unclassified(),
  )
  builder.token(SampleKind::Ident, "before")
  let err : SampleBuildFailure? = try {
    builder.node(SampleKind::Expr, () => {
      builder.token(SampleKind::Ident, "partial")
      builder.start_node(SampleKind::Expr)
      builder.token(SampleKind::Ident, "nested")
      raise SampleBuildFailure::Aborted
    })
    None
  } catch {
    e => Some(e)
  }
  assert_eq(err, Some(SampleBuildFailure::Aborted))
  builder.token(SampleKind::Ident, "after")
  let root = builder.finish()
  assert_eq(root.text(), "beforeafter")
  assert_eq(root.children().count(), 0)
  assert_eq(root.token_count(), 2)
}

///|
test "Interner::intern_token accepts any K : ToRawKind" {
  let interner = @seam.Interner()
  let a = interner.intern_token(SampleKind::Ident, "alpha")
  let b = interner.intern_token(@seam.RawKind(2), "alpha")
  assert_eq(a, b)
  assert_eq(interner.size(), 1)
}

///|
priv struct SampleView(@seam.SyntaxNode)

///|
impl @seam.AstView for SampleView with fn syntax_node(self) {
  self.0
}

///|
test "AstView provides default span, text, and error accessors" {
  let ws = @seam.RawKind(10)
  let err_kind = @seam.RawKind(11)
  let policy = @seam.CstMetadataPolicy([ws], error_kind=err_kind)
  let builder = @seam.TreeBuilder(SampleKind::Root, policy~)
  builder.node(SampleKind::Expr, () => {
    builder.token(ws, "  ")
    builder.token(SampleKind::Ident, "hi")
    builder.token(ws, " ")
  })
  let syntax = @seam.SyntaxNode(builder.finish())
  guard syntax.first_child() is Some(expr_node) else { abort("expected expr") }
  let view = SampleView(expr_node)
  assert_eq(@seam.AstView::start(view), 0)
  assert_eq(@seam.AstView::end(view), 5)
  assert_eq(@seam.AstView::text(view), "  hi ")
  assert_eq(@seam.AstView::tight_span(view), (2, 4))
  assert_eq(@seam.AstView::has_any_error(view), false)
}

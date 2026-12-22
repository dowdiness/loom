// Tests for the parser — migrated from AstNode to SyntaxNode + Term.

///|
fn parse_tree_test_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-parse-tree-test")
}

///|
test "parse_cstsimple integer" {
  let (cst, _) = @lambda.parse_cst(parse_tree_test_source_id(), "42")
  let root = @seam.SyntaxNode(cst)
  let node = root.nth_child(0).unwrap()
  inspect(@ast.print_term(@lambda.syntax_node_to_term(root)), content="42")
  inspect(node.start(), content="0")
  inspect(node.end(), content="2")
}

///|
test "parse_cstsimple variable" {
  let (cst, _) = @lambda.parse_cst(parse_tree_test_source_id(), "x")
  let root = @seam.SyntaxNode(cst)
  let node = root.nth_child(0).unwrap()
  inspect(@ast.print_term(@lambda.syntax_node_to_term(root)), content="x")
  inspect(node.start(), content="0")
  inspect(node.end(), content="1")
}

///|
test "parse_cstidentity function" {
  let (cst, _) = @lambda.parse_cst(parse_tree_test_source_id(), "(x) => x")
  let root = @seam.SyntaxNode(cst)
  let node = root.nth_child(0).unwrap()
  inspect(
    @ast.print_term(@lambda.syntax_node_to_term(root)),
    content="(x) => x",
  )
  inspect(node.start(), content="0")
  inspect(node.end() >= 3, content="true")
}

///|
test "parse_cstbinary operator" {
  let (cst, _) = @lambda.parse_cst(parse_tree_test_source_id(), "1 + 2")
  let root = @seam.SyntaxNode(cst)
  inspect(@ast.print_term(@lambda.syntax_node_to_term(root)), content="1 + 2")
  let node = root.nth_child(0).unwrap()
  let v = @syntax.BinaryExprCst::cast(node.cst_node()).unwrap()
  inspect(v.operands().count(), content="2")
  let children = node.children().to_array()
  inspect(children[0].start(), content="0")
  inspect(children[1].start() >= 3, content="true")
}

///|
test "parse_cstapplication" {
  let (cst, _) = @lambda.parse_cst(parse_tree_test_source_id(), "f x")
  let root = @seam.SyntaxNode(cst)
  inspect(@ast.print_term(@lambda.syntax_node_to_term(root)), content="f x")
  let node = root.nth_child(0).unwrap()
  let v = @syntax.AppExprCst::cast(node.cst_node()).unwrap()
  // func + 1 arg = 2 children total
  inspect(v.args().count() + 1, content="2")
}

///|
test "parse_cstif-then-else" {
  let (cst, _) = @lambda.parse_cst(
    parse_tree_test_source_id(),
    "if x then y else z",
  )
  let root = @seam.SyntaxNode(cst)
  inspect(
    @ast.print_term(@lambda.syntax_node_to_term(root)),
    content="if x then y else z",
  )
  let node = root.nth_child(0).unwrap()
  let v = @syntax.IfExprCst::cast(node.cst_node()).unwrap()
  // condition + then + else = 3 children
  inspect(
    [v.condition(), v.then_branch(), v.else_branch()]
    .iter()
    .filter(fn(x) { x is Some(_) })
    .count(),
    content="3",
  )
}

///|
test "parse_cstcomplex expression" {
  let (cst, _) = @lambda.parse_cst(parse_tree_test_source_id(), "(f, x) => f x")
  let root = @seam.SyntaxNode(cst)
  let printed = @ast.print_term(@lambda.syntax_node_to_term(root))
  inspect(printed, content="(f) => (x) => f x")
  let node = root.nth_child(0).unwrap()
  let v = @syntax.LambdaExprCst::cast(node.cst_node()).unwrap()
  inspect(v.body() is Some(_), content="true")
}

///|
test "parse_cstpreserves source positions" {
  let (cst, _) = @lambda.parse_cst(parse_tree_test_source_id(), "  x  +  y  ")
  let root = @seam.SyntaxNode(cst)
  let node = root.nth_child(0).unwrap()
  inspect(
    @syntax.BinaryExprCst::cast(node.cst_node()) is Some(_),
    content="true",
  )
  let operands = node.children().to_array()
  // x and y positions: SyntaxNode.start() includes leading whitespace/trivia
  // so we just verify they're ordered correctly and y comes after x
  inspect(operands[0].start() >= 0, content="true")
  inspect(operands[0].end() >= 1, content="true")
  inspect(operands[1].start() > operands[0].end(), content="true")
}

///|
test "syntax_node_to_term: missing lambda body produces Term::Error" {
  let (cst, _) = @lambda.parse_cst(parse_tree_test_source_id(), "(x) =>")
  let root = @seam.SyntaxNode(cst)
  let term = @lambda.syntax_node_to_term(root)
  // Body of the lambda should be Term::Error — direct structural match
  inspect(
    match term {
      @ast.Term::Lam(_, @ast.Term::Error(_)) => true
      _ => false
    },
    content=(
      #|true
    ),
  )
}

///|
// Helper: parse source, return the first TypeAnnot's type child.
fn extract_type_node(src : String) -> @seam.SyntaxNode? {
  let (cst, _) = @lambda.parse_cst(parse_tree_test_source_id(), src)
  let root = @seam.SyntaxNode(cst)
  fn find_type_in(n : @seam.SyntaxNode) -> @seam.SyntaxNode? {
    if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.SyntaxKind::TypeAnnot {
      // first interior child of TypeAnnot is the type expression
      let cs = n.children().to_array()
      if cs.length() > 0 {
        return Some(cs[0])
      }
      return None
    }
    for c in n.children() {
      match find_type_in(c) {
        Some(x) => return Some(x)
        None => continue
      }
    }
    None
  }
  find_type_in(root)
}

///|
test "type_of_node: TInt" {
  let n = extract_type_node("(x : Int) => x").unwrap()
  inspect(@typecheck.type_of_node(n), content="Int")
}

///|
test "type_of_node: TUnit" {
  let n = extract_type_node("(x : Unit) => x").unwrap()
  inspect(@typecheck.type_of_node(n), content="Unit")
}

///|
test "type_of_node: arrow" {
  let n = extract_type_node("(x : Int -> Int) => x").unwrap()
  inspect(@typecheck.type_of_node(n), content="Int -> Int")
}

///|
test "type_of_node: right-associative arrow" {
  let n = extract_type_node("(x : Int -> Int -> Int) => x").unwrap()
  inspect(@typecheck.type_of_node(n), content="Int -> Int -> Int")
}

///|
fn typed_from_source(src : String) -> @typecheck.TypedTerm {
  let (cst, _) = @lambda.parse_cst(parse_tree_test_source_id(), src)
  let root = @seam.SyntaxNode(cst)
  @typecheck.convert_from_cst(root)
}

///|
test "convert_from_cst: int literal" {
  inspect(typed_from_source("42"), content="Int(42)")
}

///|
test "convert_from_cst: var" {
  inspect(typed_from_source("x"), content="Var(\"x\")")
}

///|
test "convert_from_cst: hole" {
  inspect(typed_from_source("_"), content="Hole(0)")
}

///|
test "convert_from_cst: unannotated lambda" {
  inspect(typed_from_source("(x) => x"), content="Lam(\"x\", None, Var(\"x\"))")
}

///|
test "convert_from_cst: nested unannotated lambdas" {
  inspect(
    typed_from_source("(x, y) => x"),
    content="Lam(\"x\", None, Lam(\"y\", None, Var(\"x\")))",
  )
}

///|
test "convert_from_cst: annotated lambda Int" {
  inspect(
    typed_from_source("(x : Int) => x"),
    content="Lam(\"x\", Some(TInt), Var(\"x\"))",
  )
}

///|
test "convert_from_cst: annotated lambda arrow" {
  inspect(
    typed_from_source("(f : Int -> Int) => f"),
    content="Lam(\"f\", Some(TArrow(TInt, TInt)), Var(\"f\"))",
  )
}

///|
test "convert_from_cst: annotated lambda typechecks clean via infer" {
  let term = typed_from_source("(x : Int) => x")
  let result = @typecheck.infer(@typecheck.TypeEnv::Empty, term)
  inspect(result.had_error, content="false")
  inspect(result.typ, content="Int -> Int")
}

///|
test "convert_from_cst: application" {
  inspect(
    typed_from_source("((x : Int) => x) 5"),
    content="App(Lam(\"x\", Some(TInt), Var(\"x\")), Int(5))",
  )
}

///|
test "convert_from_cst: application multi-arg" {
  inspect(
    typed_from_source("f 1 2"),
    content="App(App(Var(\"f\"), Int(1)), Int(2))",
  )
}

///|
test "convert_from_cst: binary op plus" {
  inspect(typed_from_source("1 + 2"), content="Bop(Plus, Int(1), Int(2))")
}

///|
test "convert_from_cst: binary op minus" {
  inspect(typed_from_source("3 - 1"), content="Bop(Minus, Int(3), Int(1))")
}

///|
test "convert_from_cst: if-then-else" {
  inspect(
    typed_from_source("if 1 then 2 else 3"),
    content="If(Int(1), Int(2), Int(3))",
  )
}

///|
test "convert_from_cst: block expression" {
  inspect(typed_from_source("{ 42 }"), content="Int(42)")
}

///|
test "convert_from_cst: parens transparent" {
  inspect(typed_from_source("(1 + 2)"), content="Bop(Plus, Int(1), Int(2))")
}

///|
test "convert_from_cst: let-def value form" {
  inspect(
    typed_from_source("let a = 1\na"),
    content=(
      #|Module(<ReadOnlyArray: [("a", Int(1))]>, Var("a"))
    ),
  )
}

///|
test "convert_from_cst: let-def single annotated param" {
  inspect(
    typed_from_source("fn f(x : Int) { x }\nf"),
    content=(
      #|Module(
      #|  <ReadOnlyArray: [("f", Lam("x", Some(TInt), Var("x")))]>,
      #|  Var("f"),
      #|)
    ),
  )
}

///|
test "convert_from_cst: let-def two annotated params" {
  inspect(
    typed_from_source("fn f(x : Int, y : Int) { x + y }\nf"),
    content=(
      #|Module(
      #|  <ReadOnlyArray:
      #|    [
      #|      (
      #|        "f",
      #|        Lam(
      #|          "x",
      #|          Some(TInt),
      #|          Lam("y", Some(TInt), Bop(Plus, Var("x"), Var("y"))),
      #|        ),
      #|      ),
      #|    ]>,
      #|  Var("f"),
      #|)
    ),
  )
}

///|
test "convert_from_cst: let-def mixed annotated and unannotated" {
  inspect(
    typed_from_source("fn f(x : Int, y) { x + y }\nf"),
    content=(
      #|Module(
      #|  <ReadOnlyArray:
      #|    [
      #|      (
      #|        "f",
      #|        Lam("x", Some(TInt), Lam("y", None, Bop(Plus, Var("x"), Var("y")))),
      #|      ),
      #|    ]>,
      #|  Var("f"),
      #|)
    ),
  )
}

///|
test "convert_from_cst: let-def typechecks with annotations" {
  let term = typed_from_source("fn f(x : Int, y : Int) { x + y }\nf")
  let result = @typecheck.infer(@typecheck.TypeEnv::Empty, term)
  inspect(result.had_error, content="false")
  inspect(result.typ, content="Int -> Int -> Int")
}

///|
test "convert_from_cst: two defs with body" {
  inspect(
    typed_from_source("let a = 1\nlet b = 2\na + b"),
    content=(
      #|Module(
      #|  <ReadOnlyArray: [("a", Int(1)), ("b", Int(2))]>,
      #|  Bop(Plus, Var("a"), Var("b")),
      #|)
    ),
  )
}

///|
test "convert_from_cst: defs-only source" {
  inspect(
    typed_from_source("let a = 1"),
    content=(
      #|Module(<ReadOnlyArray: [("a", Int(1))]>, Unit)
    ),
  )
}

///|
test "convert_from_cst: Pipeline preset typechecks clean" {
  let src = "let compose = (f : Int -> Int, g : Int -> Int, x : Int) => { f (g x) }\nlet double = (x : Int) => { x + x }\nlet inc = (x : Int) => { x + 1 }\nlet f = compose inc double\nf 5"
  let term = typed_from_source(src)
  let result = @typecheck.infer(@typecheck.TypeEnv::Empty, term)
  inspect(result.had_error, content="false")
  inspect(result.typ, content="Int")
}

///|
test "type_of_node: malformed returns TError" {
  // `(x :) => x` — parser emits empty TypeAnnot (no type child).
  // extract_type_node returns None. The TypeAnnot itself is the error signal.
  // We call type_of_node on the TypeAnnot node directly, which returns TError.
  let (cst, _) = @lambda.parse_cst(parse_tree_test_source_id(), "(x :) => x")
  let root = @seam.SyntaxNode(cst)
  fn find_type_annot(n : @seam.SyntaxNode) -> @seam.SyntaxNode? {
    if @syntax.SyntaxKind::from_raw(n.kind()) == @syntax.SyntaxKind::TypeAnnot {
      return Some(n)
    }
    for c in n.children() {
      match find_type_annot(c) {
        Some(x) => return Some(x)
        None => continue
      }
    }
    None
  }
  // When TypeAnnot has no children, type_of_node on the TypeAnnot itself gives TError
  let annot = find_type_annot(root).unwrap()
  let cs = annot.children().to_array()
  // Empty TypeAnnot → TError via unknown-kind fallback
  if cs.length() == 0 {
    // No type child: simulate TError by checking what type_of_node does with TypeAnnot kind
    inspect(@typecheck.type_of_node(annot), content="<error>")
  } else {
    inspect(@typecheck.type_of_node(cs[0]), content="<error>")
  }
}

///|
test "convert_from_cst: arrow lambda missing param → Error" {
  // `() => 1` — parser emits an empty ParamList. Walker must surface this
  // as TypedTerm::Error rather than silently producing a lambda with an empty
  // parameter name.
  inspect(
    typed_from_source("() => 1"),
    content=(
      #|Error("malformed lambda: missing parameter name")
    ),
  )
}

///|
test "convert_from_cst: empty fn param list degrades to value binding" {
  inspect(
    typed_from_source("fn f() { 1 }\nf"),
    content=(
      #|Module(<ReadOnlyArray: [("f", Int(1))]>, Var("f"))
    ),
  )
}

///|
test "convert_from_cst: multi-def ordering preserved under recovery" {
  // The walker should still produce a Module with `a` as the first def, regardless of
  // what the middle def looks like.
  // Use a def whose init is itself a malformed let — parser recovers with an error structure.
  let term = typed_from_source("let a = 1\nlet b = let c = 3 c\nc")
  let repr = term.to_string()
  // Module should contain "a" as the first def-name.
  let idx_a = match repr.find("\"a\"") {
    Some(i) => i
    None => -1
  }
  let idx_b = match repr.find("\"b\"") {
    Some(i) => i
    None => -1
  }
  // If both present, a precedes b. If only a is present, that's also ok — it means
  // the walker preserved a and gave up on later defs.
  inspect(idx_a >= 0, content="true")
  if idx_b >= 0 {
    inspect(idx_a < idx_b, content="true")
  }
}

///|
test "convert_from_cst: trailing junk after body → Error in body" {
  // `let a = 1\nx )` — after the body expression `x`, the unbalanced `)`
  // produces an ErrorNode. Walker must rewrite the body as Error so the
  // typechecker surfaces a diagnostic; silently dropping the trailing
  // junk would let `x` be reported as the only error (unbound variable),
  // hiding the real parse failure.
  inspect(
    typed_from_source("let a = 1\nx )"),
    content=(
      #|Module(
      #|  <ReadOnlyArray: [("a", Int(1))]>,
      #|  Error("trailing junk after expression"),
      #|)
    ),
  )
}

///|
test "convert_from_cst: lambda missing ident triggers typecheck diagnostic" {
  // End-to-end: malformed lambda must surface as a typecheck diagnostic
  // (rather than silently typechecking as some weird binding).
  let term = typed_from_source("() => 1")
  let result = @typecheck.infer(@typecheck.TypeEnv::Empty, term)
  inspect(result.had_error, content="true")
}

///|
test "convert_from_cst: empty block is Unit" {
  // `{}` has no definitions and no body, so its value is Unit, exactly like
  // a defs-only block's missing body.
  inspect(typed_from_source("{}"), content="Unit")
}

///|
test "an unclosed empty block stays an error" {
  // The user has not finished typing `{`, so no value exists yet.
  for source in ["{", "{ ", "let x = {", "fn f(x) {"] {
    let (term, diagnostics) = @lambda.parse_term(
      @diagnostic.SourceId("lambda-unclosed-block"),
      source,
    )
    assert_true(diagnostics.length() > 0)
    assert_true(@ast.print_term(term).contains("<error: unclosed block>"))
    let typed = typed_from_source(source)
    assert_true(@typecheck.infer(@typecheck.TypeEnv::Empty, typed).had_error)
  }
}

///|
test "convert_from_cst: empty block typechecks as Unit" {
  let term = typed_from_source("{}")
  let result = @typecheck.infer(@typecheck.TypeEnv::Empty, term)
  inspect(result.had_error, content="false")
}

///|
test "syntax_node_to_term: empty block folds like any block" {
  let (term, diagnostics) = @lambda.parse_term(
    @diagnostic.SourceId("lambda-empty-block"),
    "{}",
  )
  inspect(diagnostics.length(), content="0")
  inspect(term, content="Module(<ReadOnlyArray: []>, Unit)")
  // A lambda body keeps its block, as `(x) => { 1 }` does.
  let (lambda, _) = @lambda.parse_term(
    @diagnostic.SourceId("lambda-empty-block"),
    "(x) => {}",
  )
  inspect(lambda, content="Lam(\"x\", Module(<ReadOnlyArray: []>, Unit))")
  // A definition initializer unwraps a definition-free block to its body.
  let (definition, _) = @lambda.parse_term(
    @diagnostic.SourceId("lambda-empty-block"),
    "let x = {}\nx",
  )
  inspect(
    definition,
    content=(
      #|Module(<ReadOnlyArray: [("x", Unit)]>, Var("x"))
    ),
  )
}

///|
test "convert_from_cst: missing let name → Error" {
  // `let = 1` — parser inserted an error placeholder where the binding
  // name should be. Without the check, `token_text(IdentToken)` returns
  // `""`, binding the empty name in the Module env and silently
  // accepting the malformed definition.
  inspect(
    typed_from_source("let = 1"),
    content=(
      #|Module(
      #|  <ReadOnlyArray:
      #|    [("", Error("malformed let definition: missing name"))]>,
      #|  Unit,
      #|)
    ),
  )
}

///|
test "convert_from_cst: defs-only block preserves Module" {
  // Regression guard: `{ let x = 1 }` has defs but no trailing body.
  // Must produce a Module (not Error("empty block")) — empty-block
  // detection should only fire when BOTH defs and body are absent.
  inspect(
    typed_from_source("{ let x = 1 }"),
    content=(
      #|Module(<ReadOnlyArray: [("x", Int(1))]>, Unit)
    ),
  )
}

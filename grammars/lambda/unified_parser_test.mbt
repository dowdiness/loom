// ReactiveParser tests: correctness of the reactive surface
// (source -> syntax_tree/diagnostics + derive_ast) and parity with direct
// parse output. Covers both update paths: `replace_source` (full reparse)
// and `apply_changes` (CST-node-level reuse).

///|
fn unified_parser_test_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-unified-parser-test")
}

// ── Step-based error recovery ────────────────────────────────────────────────

///|
test "Parser: step-based lexer recovers invalid chars without lex error" {
  let parser = @reactive.ReactiveParser(
    "@invalid",
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  ignore(parser.syntax_tree().read_or_abort())
}

///|
test "Parser: step-based recovery produces parse tree not ErrorNode" {
  let parser = @reactive.ReactiveParser(
    "@invalid",
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  let ast = parser.derive_ast(@lambda.lambda_fold_node)
  let term = ast.read_or_abort()
  inspect(
    match term {
      @ast.Term::Error(msg) => !msg.contains("lex error")
      _ => true
    },
    content="true",
  )
}

///|
test "Parser: step-based recovery diagnostics are not fatal lex errors" {
  let parser = @reactive.ReactiveParser(
    "@invalid",
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  let diags = parser.diagnostics().read_or_abort().format()
  inspect(diags.length() > 0, content="true")
  inspect(diags[0].contains("tokenization: "), content="false")
}

// ── Parse-error path (lex succeeds, parser reports errors) ───────────────────

///|
test "Parser: parse error still publishes syntax_tree" {
  let parser = @reactive.ReactiveParser(
    "(x) =>",
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  ignore(parser.syntax_tree().read_or_abort())
}

///|
test "Parser: parse error produces non-empty diagnostics" {
  let parser = @reactive.ReactiveParser(
    "(x) =>",
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  assert_eq(parser.diagnostics().read_or_abort().length() > 0, true)
}

// ── Happy path ───────────────────────────────────────────────────────────────

///|
test "Parser: valid input - integer addition" {
  let parser = @reactive.ReactiveParser(
    "1 + 2",
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  let ast = parser.derive_ast(@lambda.lambda_fold_node)
  inspect(
    @ast.print_term(ast.read_or_abort()),
    content=(
      #|1 + 2
    ),
  )
}

///|
test "Parser: valid input - lambda expression" {
  let parser = @reactive.ReactiveParser(
    "(x) => x",
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  let ast = parser.derive_ast(@lambda.lambda_fold_node)
  match ast.read_or_abort() {
    @ast.Term::Lam("x", _) => ()
    other => abort("expected Lam(x,...), got: " + other.to_string())
  }
}

///|
test "Parser: valid input - syntax_tree exists" {
  let parser = @reactive.ReactiveParser(
    "(f, x) => f x",
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  ignore(parser.syntax_tree().read_or_abort())
}

// ── Mutation: replace_source ─────────────────────────────────────────────────

///|
test "Parser: replace_source updates ast" {
  let parser = @reactive.ReactiveParser(
    "1",
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  let ast = parser.derive_ast(@lambda.lambda_fold_node)
  let t1 = ast.read_or_abort()
  let _ = parser.replace_source("2")
  let t2 = ast.read_or_abort()
  inspect(@ast.print_term(t1), content="1")
  inspect(@ast.print_term(t2), content="2")
}

///|
test "Parser: replace_source same value preserves ast (Eq)" {
  let source = "(f, x) => f x"
  let parser = @reactive.ReactiveParser(
    source,
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  let ast = parser.derive_ast(@lambda.lambda_fold_node)
  let t1 = ast.read_or_abort()
  let _ = parser.replace_source(source)
  let t2 = ast.read_or_abort()
  assert_eq(t1, t2)
}

///|
test "Parser: replace_source from error-recovery input to valid" {
  let parser = @reactive.ReactiveParser(
    "@invalid",
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  let ast = parser.derive_ast(@lambda.lambda_fold_node)
  ignore(parser.syntax_tree().read_or_abort())
  let _ = parser.replace_source("1 + 2")
  ignore(parser.syntax_tree().read_or_abort())
  inspect(
    @ast.print_term(ast.read_or_abort()),
    content=(
      #|1 + 2
    ),
  )
  inspect(parser.diagnostics().read_or_abort().length(), content="0")
}

// ── Mutation: apply_changes ──────────────────────────────────────────────────

///|
test "Parser: apply_changes updates source, ast, diagnostics" {
  let parser = @reactive.ReactiveParser(
    "1 + 2",
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  let ast = parser.derive_ast(@lambda.lambda_fold_node)
  inspect(
    @ast.print_term(ast.read_or_abort()),
    content=(
      #|1 + 2
    ),
  )
  inspect(parser.diagnostics().read_or_abort().length(), content="0")
  let changes = @text_change.ChangeSet(source_length=5, changes=[
    @text_change.TextChange::ReplaceRange(
      start=0,
      delete_len=5,
      inserted="3 + 4",
    ),
  ])
  let _ = try! parser.apply_changes(changes)
  inspect(parser.source().read_or_abort(), content="3 + 4")
  inspect(
    @ast.print_term(ast.read_or_abort()),
    content=(
      #|3 + 4
    ),
  )
  inspect(parser.diagnostics().read_or_abort().length(), content="0")
}

///|
test "Parser: apply_changes from error state to valid" {
  let parser = @reactive.ReactiveParser(
    "(x) =>",
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  let ast = parser.derive_ast(@lambda.lambda_fold_node)
  assert_eq(parser.diagnostics().read_or_abort().length() > 0, true)
  let changes = @text_change.ChangeSet(source_length=6, changes=[
    @text_change.TextChange::ReplaceRange(start=6, delete_len=0, inserted=" x"),
  ])
  let _ = try! parser.apply_changes(changes)
  inspect(parser.source().read_or_abort(), content="(x) => x")
  match ast.read_or_abort() {
    @ast.Term::Lam("x", _) => ()
    other => abort("expected Lam(x,...), got: " + other.to_string())
  }
  inspect(parser.diagnostics().read_or_abort().length(), content="0")
}

// ── Parity with direct parse ──────────────────────────────────────────────────

///|
test "Parser: parity with parse" {
  let sources : Array[String] = [
    "(x) => x      +                   1", "(x) => (y) => y + x", "if true then 1 else 4",
    "(a, b, c) => if c then a b else 124321 - 31 + a c", "10 - 3 + 1",
  ]
  for source in sources {
    let source_id = unified_parser_test_source_id()
    let parser = @reactive.ReactiveParser(
      source,
      @lambda.lambda_language,
      source_id~,
    )
    let ast = parser.derive_ast(@lambda.lambda_fold_node)
    let direct = @lambda.parse(source_id, source) catch {
      _ => abort("unexpected parse error in valid source: " + source)
    }
    inspect(
      @ast.print_term(ast.read_or_abort()),
      content=@ast.print_term(direct),
    )
  }
}

///|
test "Parser: Term Eq holds after round-trip source change" {
  let parser = @reactive.ReactiveParser(
    "(x) => x",
    @lambda.lambda_language,
    source_id=unified_parser_test_source_id(),
  )
  let ast = parser.derive_ast(@lambda.lambda_fold_node)
  let t1 = ast.read_or_abort()
  let _ = parser.replace_source("y")
  let _ = ast.read_or_abort()
  let _ = parser.replace_source("(x) => x")
  let t3 = ast.read_or_abort()
  inspect(t1 == t3, content="true")
}

///|
test "derive_ast with ReadOnlyArray Module backdates on trivia and no-op edits" {
  let id = @diagnostic.SourceId("lambda-derive-ast-backdate")
  let source = "let x = 1\nx + 2"
  let parser = @reactive.ReactiveParser(
    source,
    @lambda.lambda_language,
    source_id=id,
  )
  let mut fold_calls = 0
  let ast = parser.derive_ast(fn(node, recurse) {
    fold_calls += 1
    @lambda.lambda_fold_node(node, recurse)
  })
  let mut downstream_runs = 0
  let def_count = @incr.Derived(
    parser.runtime(),
    () => {
      downstream_runs += 1
      match ast.read_or_abort() {
        @ast.Term::Module(defs, _) => defs.length()
        _ => 0
      }
    },
    label="lambda_def_count",
  )
  assert_eq(def_count.read_or_abort(), 1)
  assert_eq(downstream_runs, 1)

  // Trivia-only edit: AST is structurally equal so downstream backdates.
  let trivia_edit = try! @text_change.ChangeSet(source_length=source.length(), changes=[
    @text_change.ReplaceRange(start=5, delete_len=1, inserted="   "),
  ])
  try! parser.apply_changes(trivia_edit)
  assert_eq(def_count.read_or_abort(), 1)
  assert_eq(downstream_runs, 1)

  // Identical source replacement: syntax_view backdates and skips fold.
  let fold_calls_before_noop = fold_calls
  parser.replace_source(parser.source().read_or_abort())
  assert_eq(def_count.read_or_abort(), 1)
  assert_eq(downstream_runs, 1)
  assert_eq(fold_calls, fold_calls_before_noop)
}

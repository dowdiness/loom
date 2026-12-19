// Integration tests for attach_typecheck — wires the unified `Parser[Term]`
// to the bidirectional type checker and verifies end-to-end flow on edit.

///|
fn typed_parser_test_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-typed-parser-test")
}

///|
test "attach_typecheck: clean program has zero diagnostics" {
  let parser = @reactive.ReactiveParser(
    "1 + 2",
    @lambda.lambda_language,
    source_id=typed_parser_test_source_id(),
  )
  let typed = @lambda.attach_typecheck(parser)
  let result = typed.get()
  inspect(result.body_type.typ, content="Int")
  inspect(result.body_type.had_error, content="false")
  inspect(result.all_diagnostics.length(), content="0")
}

///|
test "attach_typecheck: unbound variable surfaces diagnostic" {
  let parser = @reactive.ReactiveParser(
    "x + 1",
    @lambda.lambda_language,
    source_id=typed_parser_test_source_id(),
  )
  let typed = @lambda.attach_typecheck(parser)
  let result = typed.get()
  inspect(result.body_type.had_error, content="true")
  inspect(result.all_diagnostics.length(), content="1")
  inspect(result.all_diagnostics[0].message, content="unbound variable: x")
}

///|
test "attach_typecheck: unannotated lambda surfaces diagnostic" {
  let parser = @reactive.ReactiveParser(
    "(x) => x",
    @lambda.lambda_language,
    source_id=typed_parser_test_source_id(),
  )
  let typed = @lambda.attach_typecheck(parser)
  let result = typed.get()
  inspect(result.body_type.had_error, content="true")
  inspect(result.all_diagnostics.length(), content="1")
  inspect(result.all_diagnostics[0].message, content="missing type annotation")
}

///|
test "attach_typecheck: edit flows through set_source (clean → error)" {
  let parser = @reactive.ReactiveParser(
    "1 + 2",
    @lambda.lambda_language,
    source_id=typed_parser_test_source_id(),
  )
  let typed = @lambda.attach_typecheck(parser)
  inspect(typed.get().all_diagnostics.length(), content="0")
  parser.replace_source("x + 1")
  let r = typed.get()
  inspect(r.all_diagnostics.length(), content="1")
  inspect(r.all_diagnostics[0].message, content="unbound variable: x")
}

///|
test "attach_typecheck: edit flows through set_source (error → clean)" {
  let parser = @reactive.ReactiveParser(
    "x + 1",
    @lambda.lambda_language,
    source_id=typed_parser_test_source_id(),
  )
  let typed = @lambda.attach_typecheck(parser)
  inspect(typed.get().all_diagnostics.length(), content="1")
  parser.replace_source("1 + 2")
  let r = typed.get()
  inspect(r.body_type.typ, content="Int")
  inspect(r.all_diagnostics.length(), content="0")
}

///|
test "attach_typecheck: edit flows through apply_edit (clean → error)" {
  // apply_edit is the CST-reuse path — covers the same publication contract
  // as set_source but exercises the incremental engine underneath.
  let parser = @reactive.ReactiveParser(
    "1 + 2",
    @lambda.lambda_language,
    source_id=typed_parser_test_source_id(),
  )
  let typed = @lambda.attach_typecheck(parser)
  inspect(typed.get().all_diagnostics.length(), content="0")
  parser.apply_changes(
    @text_change.ChangeSet(source_length=5, changes=[
      @text_change.TextChange::ReplaceRange(
        start=0,
        delete_len=5,
        inserted="x + 1",
      ),
    ]),
  )
  let r = typed.get()
  inspect(r.all_diagnostics.length(), content="1")
  inspect(r.all_diagnostics[0].message, content="unbound variable: x")
}

///|
test "attach_typecheck: parse error does not abort the pipeline" {
  // "(x) =>" is a parse error — the grammar cannot complete the lambda body.
  // Pipeline must still produce a ModuleTypeResult; reading it must not
  // abort. Recovery on a subsequent edit is also exercised.
  let parser = @reactive.ReactiveParser(
    "(x) =>",
    @lambda.lambda_language,
    source_id=typed_parser_test_source_id(),
  )
  let typed = @lambda.attach_typecheck(parser)
  let _ = typed.get()
  parser.replace_source("1 + 2")
  let r = typed.get()
  inspect(r.body_type.typ, content="Int")
  inspect(r.all_diagnostics.length(), content="0")
}

///|
test "attach_typecheck: unrecognized source produces a diagnostic, recovers on edit" {
  // Lambda's step-based lexer + `error_token` makes `@invalid` recoverable at
  // the lex layer — Parser publishes a recovered syntax tree with an
  // ErrorNode child. `convert_from_cst` reaches its unhandled-kind
  // arm and emits a `TypedTerm::Error` the typechecker surfaces as a
  // diagnostic. Covers the CST-error branch of the bridge and recovery on
  // a subsequent clean edit.
  let parser = @reactive.ReactiveParser(
    "@invalid",
    @lambda.lambda_language,
    source_id=typed_parser_test_source_id(),
  )
  let typed = @lambda.attach_typecheck(parser)
  let initial = typed.get()
  inspect(initial.body_type.had_error, content="true")
  inspect(initial.all_diagnostics.length(), content="1")
  inspect(initial.all_diagnostics[0].message, content="error node")
  parser.replace_source("1 + 2")
  let r = typed.get()
  inspect(r.body_type.typ, content="Int")
  inspect(r.all_diagnostics.length(), content="0")
}

///|
test "attach_typecheck: dispose cleans up without affecting parser" {
  let parser = @reactive.ReactiveParser(
    "1 + 2",
    @lambda.lambda_language,
    source_id=typed_parser_test_source_id(),
  )
  let typed = @lambda.attach_typecheck(parser)
  let _ = typed.get()
  typed.dispose()
  // Parser still works after typechecker scope is disposed.
  parser.replace_source("42")
  inspect(
    @lambda.syntax_node_to_term(parser.syntax_tree().read_or_abort())
    |> @ast.print_term,
    content="42",
  )
}

///|
test "attach_typecheck: chain survives Runtime::gc()" {
  // The persistent watch on the result Derived must keep the entire
  // reactive chain reachable — bridge Derived, parser syntax-tree Derived,
  // internal inputs. Without it, `rt.gc()` would dispose all interior
  // cells and the next read would abort.
  let parser = @reactive.ReactiveParser(
    "1 + 2",
    @lambda.lambda_language,
    source_id=typed_parser_test_source_id(),
  )
  let typed = @lambda.attach_typecheck(parser)
  let _ = typed.get()
  parser.runtime().gc()
  parser.replace_source("3 + 4")
  let r = typed.get()
  inspect(r.body_type.typ, content="Int")
  inspect(r.all_diagnostics.length(), content="0")
}

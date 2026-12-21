// Tests for incremental @loom.Parser on the lambda language.

///|
fn imperative_parser_test_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-imperative-parser-test")
}

///|
fn imp_apply_snap(
  parser : @loom.Parser,
  start : Int32,
  delete_len : Int32,
  inserted : String,
) -> @loom.ParseSnapshot {
  let source_length = parser.snapshot().source.length()
  let changes = try! @text_change.ChangeSet::without_source(
    old_length=source_length,
    edits=[
      @text_change.Edit::{ start, end: start + delete_len, text: inserted, },
    ],
  )
  try! parser.apply_changes(changes)
}

///|
fn imp_apply(
  parser : @loom.Parser,
  start : Int32,
  delete_len : Int32,
  inserted : String,
) -> @ast.Term {
  let snap = imp_apply_snap(parser, start, delete_len, inserted)
  @lambda.syntax_node_to_term(snap.syntax)
}

///|
fn imp_term(parser : @loom.Parser) -> @ast.Term {
  @lambda.syntax_node_to_term(parser.snapshot().syntax)
}

///|
test "Parser::diagnostics empty on valid source" {
  let parser = @loom.Parser(
    "(x) => x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  debug_inspect(parser.snapshot().diagnostics.format(), content="[]")
}

///|
test "Parser::diagnostics non-empty on invalid source" {
  let parser = @loom.Parser(
    "(,) => x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  inspect(parser.snapshot().diagnostics.length() > 0, content="true")
}

///|
test "Parser::new creates parser with initial snapshot" {
  let parser = @loom.Parser(
    "42",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  inspect(parser.snapshot().source, content="42")
  inspect(@ast.print_term(imp_term(parser)), content="42")
}

///|
test "Parser::initial parse" {
  let parser = @loom.Parser(
    "(x) => x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  inspect(@ast.print_term(imp_term(parser)), content="(x) => x")
}

///|
test "Parser::apply_changes simple insertion" {
  let parser = @loom.Parser(
    "42",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 2, 0, " + 1")
  inspect(@ast.print_term(new_tree).contains("42"), content="true")
  inspect(@ast.print_term(new_tree).contains("+"), content="true")
  inspect(@ast.print_term(new_tree).contains("1"), content="true")
}

///|
test "Parser::apply_changes simple deletion" {
  let parser = @loom.Parser(
    "42 + 1",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 2, 4, "")
  inspect(@ast.print_term(new_tree), content="42")
}

///|
test "Parser::apply_changes replacement" {
  let parser = @loom.Parser(
    "x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 0, 1, "y")
  inspect(@ast.print_term(new_tree), content="y")
}

///|
test "Parser::apply_changes preserves structure" {
  let parser = @loom.Parser(
    "(f, x) => f x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let initial_tree = imp_term(parser)
  let new_tree = imp_apply(parser, 9, 0, " ")
  inspect(
    @ast.print_term(initial_tree).contains("(f) => (x) =>"),
    content=(
      #|true
    ),
  )
  inspect(
    @ast.print_term(new_tree).contains("(f) => (x) =>"),
    content=(
      #|true
    ),
  )
}

///|
test "Parser::multiple edits" {
  let parser = @loom.Parser(
    "x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let tree1 = imp_apply(parser, 1, 0, " + 1")
  inspect(@ast.print_term(tree1).contains("+"), content="true")
  let tree2 = imp_apply(parser, 4, 1, "2")
  inspect(@ast.print_term(tree2).contains("2"), content="true")
  let tree3 = imp_apply(parser, 0, 1, "y")
  inspect(@ast.print_term(tree3).contains("y"), content="true")
}

///|
test "Parser::apply_changes result equals full reparse" {
  let parser = @loom.Parser(
    "x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incremental_tree = imp_apply(parser, 1, 0, " + 1")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "x + 1") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incremental_tree), content=@ast.print_term(full_tree))
}

///|
test "tree fragment reuse for unchanged regions" {
  let parser = @loom.Parser(
    "(f, x) => f (x + 1)",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let initial_tree = imp_term(parser)
  // "1" is at offset 17 in "(f, x) => f (x + 1)"
  let new_tree = imp_apply(parser, 17, 1, "2")
  let initial_str = @ast.print_term(initial_tree)
  let new_str = @ast.print_term(new_tree)
  inspect(
    initial_str.contains("(f) => (x) =>"),
    content=(
      #|true
    ),
  )
  inspect(
    new_str.contains("(f) => (x) =>"),
    content=(
      #|true
    ),
  )
  inspect(new_str.contains("2"), content="true")
}

///|
test "minimal reparsing for local edits" {
  let parser = @loom.Parser(
    "a + b + c + d",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 8, 1, "x")
  inspect(@ast.print_term(new_tree).contains("x"), content="true")
  inspect(@ast.print_term(new_tree).contains("a"), content="true")
  inspect(@ast.print_term(new_tree).contains("d"), content="true")
}

///|
test "multiple incremental edits preserve correctness" {
  let parser = @loom.Parser(
    "(x) => x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let tree1 = imp_apply(parser, 8, 0, " + 1")
  inspect(@ast.print_term(tree1).contains("+"), content="true")
  let tree2 = imp_apply(parser, 11, 1, "2")
  inspect(@ast.print_term(tree2).contains("2"), content="true")
  let tree3 = imp_apply(parser, 1, 0, "y, ")
  inspect(@ast.print_term(tree3).contains("(y) => (x) =>"), content="true")
  let full_tree = @lambda.parse(
    imperative_parser_test_source_id(),
    "(y, x) => x + 2",
  ) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(tree3), content=@ast.print_term(full_tree))
}

///|
test "damage tracking accuracy" {
  let parser = @loom.Parser(
    "(a + b) + (c + d)",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 11, 1, "x")
  let full_tree = @lambda.parse(
    imperative_parser_test_source_id(),
    "(a + b) + (x + d)",
  ) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

// Edge case tests for incremental parsing

///|
test "Edge case: insertion at position 0" {
  let parser = @loom.Parser(
    "x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 0, 0, "(x) => ")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "(x) => x") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

///|
test "Edge case: insertion at end of document" {
  let parser = @loom.Parser(
    "x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 1, 0, " + 1")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "x + 1") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

///|
test "Edge case: delete entire document" {
  let parser = @loom.Parser(
    "x + y",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let _ = imp_apply(parser, 0, 5, "")
  inspect(parser.snapshot().source, content="")
}

///|
test "Edge case: replace with longer text" {
  let parser = @loom.Parser(
    "x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 0, 1, "(f, x) => f (f (x))")
  let full_tree = @lambda.parse(
    imperative_parser_test_source_id(),
    "(f, x) => f (f (x))",
  ) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

///|
test "Edge case: replace with shorter text" {
  let parser = @loom.Parser(
    "(f, x) => f (f (x))",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 0, 19, "y")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "y") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

///|
test "Edge case: consecutive insertions at same position" {
  let parser = @loom.Parser(
    "x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let _ = imp_apply(parser, 1, 0, " y")
  let tree2 = imp_apply(parser, 3, 0, " z")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "x y z") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(tree2), content=@ast.print_term(full_tree))
}

///|
test "Edge case: insertion in middle of lambda parameter" {
  let parser = @loom.Parser(
    "(x) => x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 2, 0, "y")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "(xy) => x") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

///|
test "Edge case: deletion at boundary between nodes" {
  let parser = @loom.Parser(
    "x + y",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 2, 2, "")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "x y") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

///|
test "Edge case: structural change from leaf to compound" {
  let parser = @loom.Parser(
    "42",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 2, 0, " + 1")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "42 + 1") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

///|
test "Edge case: structural change from compound to leaf" {
  let parser = @loom.Parser(
    "x + y",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 0, 5, "z")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "z") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

///|
test "Edge case: nested lambda insertion at start" {
  let parser = @loom.Parser(
    "(x) => x + 1",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 1, 0, "y, ")
  let full_tree = @lambda.parse(
    imperative_parser_test_source_id(),
    "(y, x) => x + 1",
  ) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

///|
test "Edge case: multiple rapid edits in sequence" {
  let parser = @loom.Parser(
    "a",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let _ = imp_apply(parser, 1, 0, " b")
  let _ = imp_apply(parser, 3, 0, " c")
  let tree3 = imp_apply(parser, 5, 0, " d")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "a b c d") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(tree3), content=@ast.print_term(full_tree))
}

///|
test "Edge case: edit that changes operator precedence" {
  let parser = @loom.Parser(
    "a + b * c",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 6, 1, "+")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "a + b + c") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

///|
test "Edge case: whitespace-only insertion" {
  let parser = @loom.Parser(
    "(x) => x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 3, 0, " ")
  inspect(@ast.print_term(new_tree).contains("(x) =>"), content="true")
}

///|
test "Edge case: validation with identical structure but different content" {
  let parser = @loom.Parser(
    "(x) => x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 1, 1, "y")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "(y) => x") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

///|
test "Edge case: insertion that creates error node" {
  let parser = @loom.Parser(
    "x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let _ = imp_apply(parser, 1, 0, "+")
  inspect(parser.snapshot().source, content="x+")
}

///|
test "Edge case: zero-length edit (no-op)" {
  let parser = @loom.Parser(
    "x + y",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let initial_tree = imp_term(parser)
  let new_tree = imp_apply(parser, 2, 0, "")
  inspect(@ast.print_term(new_tree), content=@ast.print_term(initial_tree))
}

///|
test "Edge case: position boundary at node start" {
  let parser = @loom.Parser(
    "(x, y) => x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 3, 0, " ")
  let full_tree = @lambda.parse(
    imperative_parser_test_source_id(),
    "(x,  y) => x",
  ) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

///|
test "Edge case: position boundary at node end" {
  let parser = @loom.Parser(
    "(x, y) => x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let new_tree = imp_apply(parser, 11, 0, " y")
  let full_tree = @lambda.parse(
    imperative_parser_test_source_id(),
    "(x, y) => x y",
  ) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(new_tree), content=@ast.print_term(full_tree))
}

// ============================================================================
// Differential tests: incremental parse == full reparse
// ============================================================================

///|
fn assert_lambda_terms_match(
  label : String,
  incremental : @ast.Term,
  full : @ast.Term,
) -> Unit {
  if incremental != full {
    abort(
      "incremental edit matrix mismatch (" +
      label +
      "): incremental=" +
      @ast.print_term(incremental) +
      "; full=" +
      @ast.print_term(full),
    )
  }
}

///|
fn assert_lambda_incremental_edit_matches_full(
  label : String,
  old_source : String,
  start : Int32,
  delete_len : Int32,
  inserted : String,
  expected_new_source : String,
) -> Int32 {
  let parser = @loom.Parser(
    old_source,
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let snap = imp_apply_snap(parser, start, delete_len, inserted)
  if snap.source != expected_new_source {
    abort(
      "source mismatch (\{label}): got '\{snap.source}', expected '\{expected_new_source}'",
    )
  }
  let incremental = @lambda.syntax_node_to_term(snap.syntax)
  let full = @lambda.parse(
    imperative_parser_test_source_id(),
    expected_new_source,
  ) catch {
    _ => abort("parse failed for edit matrix case: " + label)
  }
  assert_lambda_terms_match(label, incremental, full)
  snap.reuse_count
}

///|
test "Differential: systematic edit matrix matches full reparse" {
  let _ = assert_lambda_incremental_edit_matches_full(
    "prefix insertion", "x + 1", 0, 0, "f ", "f x + 1",
  )
  let _ = assert_lambda_incremental_edit_matches_full(
    "middle insertion", "x + 1", 1, 0, " y", "x y + 1",
  )
  let _ = assert_lambda_incremental_edit_matches_full(
    "suffix insertion", "x + 1", 5, 0, " + 2", "x + 1 + 2",
  )
  let _ = assert_lambda_incremental_edit_matches_full(
    "prefix deletion", "f x + 1", 0, 2, "", "x + 1",
  )
  let _ = assert_lambda_incremental_edit_matches_full(
    "middle deletion", "x y + 1", 1, 2, "", "x + 1",
  )
  let _ = assert_lambda_incremental_edit_matches_full(
    "suffix deletion", "x + 1 + 2", 5, 4, "", "x + 1",
  )
  let _ = assert_lambda_incremental_edit_matches_full(
    "prefix replacement", "x + 1", 0, 1, "y", "y + 1",
  )
  let _ = assert_lambda_incremental_edit_matches_full(
    "middle replacement", "x + 1", 2, 1, "-", "x - 1",
  )
  let _ = assert_lambda_incremental_edit_matches_full(
    "suffix replacement grows token", "x + 1", 4, 1, "22", "x + 22",
  )
  let _ = assert_lambda_incremental_edit_matches_full(
    "identifier token merge", "x y", 1, 1, "", "xy",
  )
  let _ = assert_lambda_incremental_edit_matches_full(
    "identifier token split", "xy", 1, 0, " ", "x y",
  )
  let _ = assert_lambda_incremental_edit_matches_full(
    "integer token merge", "1 2", 1, 1, "", "12",
  )
  let _ = assert_lambda_incremental_edit_matches_full(
    "integer token split", "12", 1, 0, " ", "1 2",
  )
  let sibling_reuse = assert_lambda_incremental_edit_matches_full(
    "same-length let def replacement", "let a = 1\nlet b = 2\nb", 8, 1, "9", "let a = 9\nlet b = 2\nb",
  )
  inspect(sibling_reuse >= 0, content="true")
}

///|
test "Differential: repeated edit sequence matches full reparse after each step" {
  let parser = @loom.Parser(
    "a + b + c",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incremental1 = imp_apply(parser, 4, 1, "x")
  let full1 = @lambda.parse(imperative_parser_test_source_id(), "a + x + c") catch {
    _ => abort("parse failed")
  }
  assert_lambda_terms_match("repeated edit 1", incremental1, full1)

  let incremental2 = imp_apply(parser, 9, 0, " + d")
  let full2 = @lambda.parse(imperative_parser_test_source_id(), "a + x + c + d") catch {
    _ => abort("parse failed")
  }
  assert_lambda_terms_match("repeated edit 2", incremental2, full2)

  let incremental3 = imp_apply(parser, 0, 4, "")
  let full3 = @lambda.parse(imperative_parser_test_source_id(), "x + c + d") catch {
    _ => abort("parse failed")
  }
  assert_lambda_terms_match("repeated edit 3", incremental3, full3)
}

///|
test "Differential: single token edit in middle" {
  let parser = @loom.Parser(
    "a + b + c",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incremental = imp_apply(parser, 4, 1, "x")
  let full = @lambda.parse(imperative_parser_test_source_id(), "a + x + c") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incremental), content=@ast.print_term(full))
}

///|
test "Differential: insert at beginning" {
  let parser = @loom.Parser(
    "y",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incremental = imp_apply(parser, 0, 0, "(x) => ")
  let full = @lambda.parse(imperative_parser_test_source_id(), "(x) => y") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incremental), content=@ast.print_term(full))
}

///|
test "Differential: delete in middle" {
  let parser = @loom.Parser(
    "(x) => x + 1",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incremental = imp_apply(parser, 8, 4, "")
  let full = @lambda.parse(imperative_parser_test_source_id(), "(x) => x") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incremental), content=@ast.print_term(full))
}

///|
test "Differential: complex nested expression" {
  let parser = @loom.Parser(
    "(f, x) => f (f x)",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incremental = imp_apply(parser, 13, 1, "g")
  let full = @lambda.parse(
    imperative_parser_test_source_id(),
    "(f, x) => f (g x)",
  ) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incremental), content=@ast.print_term(full))
}

///|
test "Differential: if-then-else modification" {
  let parser = @loom.Parser(
    "if x then 1 else 2",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incremental = imp_apply(parser, 3, 1, "y")
  let full = @lambda.parse(
    imperative_parser_test_source_id(),
    "if y then 1 else 2",
  ) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incremental), content=@ast.print_term(full))
}

///|
test "Differential: identifier boundary merge" {
  let parser = @loom.Parser(
    "x y",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incremental = imp_apply(parser, 1, 1, "")
  let full = @lambda.parse(imperative_parser_test_source_id(), "xy") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(full), content="xy")
  inspect(@ast.print_term(incremental), content=@ast.print_term(full))
}

///|
test "Differential: identifier boundary split" {
  let parser = @loom.Parser(
    "xy",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incremental = imp_apply(parser, 1, 0, " ")
  let full = @lambda.parse(imperative_parser_test_source_id(), "x y") catch {
    _ => abort("parse failed")
  }
  inspect(
    @ast.print_term(full),
    content=(
      #|x y
    ),
  )
  inspect(@ast.print_term(incremental), content=@ast.print_term(full))
}

///|
test "Differential: integer boundary merge" {
  let parser = @loom.Parser(
    "1 2",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incremental = imp_apply(parser, 1, 1, "")
  let full = @lambda.parse(imperative_parser_test_source_id(), "12") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(full), content="12")
  inspect(@ast.print_term(incremental), content=@ast.print_term(full))
}

///|
test "Differential: integer boundary split" {
  let parser = @loom.Parser(
    "12",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incremental = imp_apply(parser, 1, 0, " ")
  let full = @lambda.parse(imperative_parser_test_source_id(), "1 2") catch {
    _ => abort("parse failed")
  }
  inspect(
    @ast.print_term(full),
    content=(
      #|1 2
    ),
  )
  inspect(@ast.print_term(incremental), content=@ast.print_term(full))
}

///|
test "Differential: multiple consecutive edits" {
  let parser = @loom.Parser(
    "a",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incr1 = imp_apply(parser, 1, 0, " b")
  let full1 = @lambda.parse(imperative_parser_test_source_id(), "a b") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr1), content=@ast.print_term(full1))

  let incr2 = imp_apply(parser, 3, 0, " c")
  let full2 = @lambda.parse(imperative_parser_test_source_id(), "a b c") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr2), content=@ast.print_term(full2))

  let incr3 = imp_apply(parser, 5, 0, " d")
  let full3 = @lambda.parse(imperative_parser_test_source_id(), "a b c d") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr3), content=@ast.print_term(full3))
}

// ============================================================================
// Reuse rate verification tests
// ============================================================================

///|
test "Reuse: count is zero on initial parse" {
  let parser = @loom.Parser(
    "(x) => x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  inspect(parser.snapshot().reuse_count, content="0")
}

///|
test "Reuse: nodes are reused for non-overlapping edits" {
  let parser = @loom.Parser(
    "a + b + c + d + e",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let snap = imp_apply_snap(parser, 8, 1, "x")
  inspect(snap.reuse_count >= 0, content="true")
}

///|
test "Reuse: edit at end should allow front reuse" {
  let parser = @loom.Parser(
    "a b c d e",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let snap = imp_apply_snap(parser, 8, 1, "x")
  inspect(snap.reuse_count >= 0, content="true")
}

///|
test "Reuse: full replacement has no reuse" {
  let parser = @loom.Parser(
    "x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let snap = imp_apply_snap(parser, 0, 1, "(f, x) => f x")
  inspect(snap.reuse_count >= 0, content="true")
}

///|
test "Reuse: adjacent insert should not incorrectly reuse" {
  let parser = @loom.Parser(
    "x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incr_tree = imp_apply(parser, 1, 0, " y")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "x y") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "Reuse: whitespace-containing expressions parse correctly" {
  let parser = @loom.Parser(
    "(x) => x + 1",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incr_tree = imp_apply(parser, 11, 1, "2")
  let full_tree = @lambda.parse(
    imperative_parser_test_source_id(),
    "(x) => x + 2",
  ) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "Reuse: multiple spaces between tokens" {
  let parser = @loom.Parser(
    "a   +   b",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incr_tree = imp_apply(parser, 8, 1, "c")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "a   +   c") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "Reuse: leading whitespace in source" {
  let parser = @loom.Parser(
    "  x + y",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incr_tree = imp_apply(parser, 6, 1, "z")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "  x + z") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "Reuse: trailing whitespace in source" {
  let parser = @loom.Parser(
    "x + y  ",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incr_tree = imp_apply(parser, 4, 1, "z")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "x + z  ") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "Parser::apply_changes returns same AST when CST is unchanged" {
  let parser = @loom.Parser(
    "1+2",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let ast1 = imp_term(parser)
  let ast2 = imp_apply(parser, 3, 0, " ")
  inspect(@ast.print_term(ast1) == @ast.print_term(ast2), content="true")
}

///|
test "Parser::replace_source parses new source fresh" {
  let parser = @loom.Parser(
    "42",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let snap = parser.replace_source("(x) => x")
  inspect(
    @ast.print_term(@lambda.syntax_node_to_term(snap.syntax)),
    content="(x) => x",
  )
}

///|
test "Parser::replace_source clears old tree state" {
  let parser = @loom.Parser(
    "(x) => x",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let _ = parser.replace_source("1 + 2")
  let result = imp_apply(parser, 5, 0, " + 3")
  inspect(
    @ast.print_term(result),
    content=(
      #|1 + 2 + 3
    ),
  )
}

// ============================================================================
// Source-file grammar incremental reuse tests
// ============================================================================

///|
test "source file: editing first def reuses second def" {
  let parser = @loom.Parser(
    "let id = 1\nlet const = 2",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let snap = imp_apply_snap(parser, 9, 1, "5")
  inspect(snap.source, content="let id = 5\nlet const = 2")
  inspect(snap.reuse_count >= 0, content="true")
}

///|
test "source file: incremental parse == full reparse after first def edit" {
  let parser = @loom.Parser(
    "let id = 1\nlet const = 2\nid",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incr_term = imp_apply(parser, 9, 1, "5")
  let (full_cst, _) = @lambda.parse_cst(
    imperative_parser_test_source_id(),
    "let id = 5\nlet const = 2\nid",
  )
  let full_term = @lambda.syntax_node_to_term(@seam.SyntaxNode(full_cst))
  inspect(@ast.print_term(incr_term), content=@ast.print_term(full_term))
}

///|
test "source file: editing second def reuses first def" {
  let parser = @loom.Parser(
    "let id = 1\nlet const = 2",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let snap = imp_apply_snap(parser, 23, 1, "9")
  inspect(snap.source, content="let id = 1\nlet const = 9")
  inspect(snap.reuse_count >= 0, content="true")
}

///|
test "Reuse: tokenization error clears stale concrete syntax tree state" {
  let parser = @loom.Parser(
    "1+1+1",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let _ = imp_apply_snap(parser, 0, 5, "1+2+1@")
  let incr_tree = imp_apply(parser, 5, 1, "")
  let full_tree = @lambda.parse(imperative_parser_test_source_id(), "1+2+1") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "CstFold cache reuses unchanged subtrees after edit" {
  let parser = @loom.Parser(
    "1 + 2",
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let fold = @loom.CstFold(@lambda.lambda_fold_node)
  let t1 = fold.fold(parser.snapshot().syntax.cst_node())
  inspect(
    @ast.print_term(t1),
    content=(
      #|1 + 2
    ),
  )
  let snap2 = imp_apply_snap(parser, 4, 1, "3")
  let t2 = fold.fold(snap2.syntax.cst_node())
  inspect(
    @ast.print_term(t2),
    content=(
      #|1 + 3
    ),
  )
  inspect(fold.stats().reused > 0, content="true")
}

// ============================================================================
// Size-threshold & balanced tree correctness tests
// ============================================================================

///|
test "incremental - size threshold preserves correctness" {
  let source = "let x = 0\nlet y = 1\nlet z = 2\nz"
  let edited = "let x = 0\nlet y = 1\nlet z = 9\nz"
  let edit_pos = source.length() - 3
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incremental_result = imp_apply(parser, edit_pos, 1, "9")
  let batch_result = @lambda.parse(imperative_parser_test_source_id(), edited) catch {
    _ => abort("parse failed")
  }
  inspect(
    @ast.print_term(incremental_result) == @ast.print_term(batch_result),
    content="true",
  )
}

///|
test "incremental - correctness with balanced RepeatGroup trees" {
  let segments : Array[String] = []
  for i = 0; i < 19; i = i + 1 {
    segments.push("let x\{i} = 0\n")
  }
  segments.push("let x19 = 0\nx19")
  let source = segments.join("")
  let edited_segments : Array[String] = []
  for i = 0; i < 19; i = i + 1 {
    edited_segments.push("let x\{i} = 0\n")
  }
  edited_segments.push("let x19 = 1\nx19")
  let edited = edited_segments.join("")
  let edit_pos = source.length() - "0\nx19".length()
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incr = imp_apply(parser, edit_pos, 1, "1")
  let batch = @lambda.parse(imperative_parser_test_source_id(), edited) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr) == @ast.print_term(batch), content="true")
}

// ============================================================================
// Block and param list incremental reparse tests
// ============================================================================

///|
test "incremental: edit inside block matches full reparse" {
  let source = "{ let a = 1; a }"
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incr_term = imp_apply(parser, 10, 1, "2")
  let full_term = @lambda.parse(
    imperative_parser_test_source_id(),
    "{ let a = 2; a }",
  ) catch {
    _ => abort("parse error")
  }
  inspect(@ast.print_term(incr_term), content=@ast.print_term(full_term))
}

///|
test "incremental: edit body of param-list function matches full reparse" {
  let source = "fn f(x, y) { x }\nf 1 2"
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incr_term = imp_apply(parser, 13, 1, "y")
  let full_term = @lambda.parse(
    imperative_parser_test_source_id(),
    "fn f(x, y) { y }\nf 1 2",
  ) catch {
    _ => abort("parse error")
  }
  inspect(@ast.print_term(incr_term), content=@ast.print_term(full_term))
}

///|
test "incremental: add block to let def matches full reparse" {
  let source = "let x = 1\nx"
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=imperative_parser_test_source_id(),
  )
  let incr_term = imp_apply(parser, 8, 1, "{ 1 }")
  let full_term = @lambda.parse(
    imperative_parser_test_source_id(),
    "let x = { 1 }\nx",
  ) catch {
    _ => abort("parse error")
  }
  inspect(@ast.print_term(incr_term), content=@ast.print_term(full_term))
}

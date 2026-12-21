// Phase 4: Subtree Reuse Correctness Tests
//
// These tests verify the Phase 4 exit criteria for subtree reuse:
// - Incremental parse ALWAYS matches full reparse (correctness invariant)
// - Parser handles various edit patterns correctly
// - Edge cases at grammar boundaries are handled

///|
fn phase4_correctness_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-phase4-correctness")
}

///|
fn phase4_apply(
  parser : @loom.Parser,
  start : Int32,
  delete_len : Int32,
  inserted : String,
) -> @ast.Term {
  let source_length = parser.snapshot().source.length()
  let changes = try! @text_change.ChangeSet::without_source(
    old_length=source_length,
    edits=[
      @text_change.Edit::{ start, end: start + delete_len, text: inserted, },
    ],
  )
  let snap = try! parser.apply_changes(changes)
  @lambda.syntax_node_to_term(snap.syntax)
}

// ============================================================================
// Section 1: Reuse Rate on Larger Inputs
// ============================================================================

///|
test "phase4: correctness on 50+ token input - localized edit" {
  let mut source = "a"
  let letters = [
    "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "o", "p", "q",
    "r", "s", "t", "u", "v", "w", "x", "y", "z",
  ]
  for letter in letters {
    source = source + " + " + letter
  }
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let len = source.length()
  let incr_tree = phase4_apply(parser, len - 1, 1, "1")
  let new_source = source[0:len - 1].to_owned() + "1"
  let full_tree = @lambda.parse(phase4_correctness_source_id(), new_source) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "phase4: reuse on application chain" {
  let source = "f a b c d e"
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let incr_tree = phase4_apply(parser, 10, 1, "x")
  let full_tree = @lambda.parse(phase4_correctness_source_id(), "f a b c d x") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "phase4: reuse on nested lambdas" {
  let source = "(a, b, c, d) => x"
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let len = source.length()
  let incr_tree = phase4_apply(parser, len - 1, 1, "y")
  let full_tree = @lambda.parse(
    phase4_correctness_source_id(),
    "(a, b, c, d) => y",
  ) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "phase4: reuse preserves correctness on complex expression" {
  let source = "(f, x) => if f x then x + 1 else x - 1"
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  // "1" is at offset 26 in "(f, x) => if f x then x + 1 else x - 1"
  let incr_tree = phase4_apply(parser, 26, 1, "2")
  let new_source = "(f, x) => if f x then x + 2 else x - 1"
  let full_tree = @lambda.parse(phase4_correctness_source_id(), new_source) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

// ============================================================================
// Section 2: Correctness on Edit Boundaries
// ============================================================================

///|
test "phase4: edit at binary operator boundary" {
  let source = "a + b - c"
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let incr_tree = phase4_apply(parser, 6, 1, "+")
  let full_tree = @lambda.parse(phase4_correctness_source_id(), "a + b + c") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "phase4: edit changes structure - app to binary" {
  let source = "x + y z"
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let incr_tree = phase4_apply(parser, 5, 1, " - ")
  let full_tree = @lambda.parse(phase4_correctness_source_id(), "x + y - z") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "phase4: edit changes app to standalone var" {
  let source = "f x"
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let incr_tree = phase4_apply(parser, 1, 2, "")
  let full_tree = @lambda.parse(phase4_correctness_source_id(), "f") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "phase4: edit extends expression" {
  let source = "x"
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let incr_tree = phase4_apply(parser, 1, 0, " y")
  let full_tree = @lambda.parse(phase4_correctness_source_id(), "x y") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

// ============================================================================
// Section 3: Reuse Across Multiple Edits
// ============================================================================

///|
test "phase4: multiple sequential edits maintain correctness" {
  let parser = @loom.Parser(
    "a + b + c",
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let tree1 = phase4_apply(parser, 0, 1, "1")
  let full1 = @lambda.parse(phase4_correctness_source_id(), "1 + b + c") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(tree1), content=@ast.print_term(full1))

  let tree2 = phase4_apply(parser, 4, 1, "2")
  let full2 = @lambda.parse(phase4_correctness_source_id(), "1 + 2 + c") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(tree2), content=@ast.print_term(full2))

  let tree3 = phase4_apply(parser, 8, 1, "3")
  let full3 = @lambda.parse(phase4_correctness_source_id(), "1 + 2 + 3") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(tree3), content=@ast.print_term(full3))
}

///|
test "phase4: typing simulation - building expression char by char" {
  let parser = @loom.Parser(
    "1",
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let _ = phase4_apply(parser, 1, 0, " +")
  let tree2 = phase4_apply(parser, 3, 0, " 2")
  let full = @lambda.parse(phase4_correctness_source_id(), "1 + 2") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(tree2), content=@ast.print_term(full))
}

// ============================================================================
// Section 4: Edge Cases
// ============================================================================

///|
test "phase4: empty to non-empty" {
  let parser = @loom.Parser(
    "x",
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let incr_tree = phase4_apply(parser, 0, 1, "(f, x) => f (f x)")
  let full_tree = @lambda.parse(
    phase4_correctness_source_id(),
    "(f, x) => f (f x)",
  ) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "phase4: whitespace-only changes" {
  let parser = @loom.Parser(
    "x+y",
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let incr_tree = phase4_apply(parser, 0, 3, "x + y")
  let full_tree = @lambda.parse(phase4_correctness_source_id(), "x + y") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "phase4: parentheses changes" {
  let parser = @loom.Parser(
    "x + y",
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let incr_tree = phase4_apply(parser, 0, 5, "(x + y)")
  let full_tree = @lambda.parse(phase4_correctness_source_id(), "(x + y)") catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "phase4: if-then-else edit in condition" {
  let parser = @loom.Parser(
    "if x then 1 else 2",
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let incr_tree = phase4_apply(parser, 3, 1, "y")
  let full_tree = @lambda.parse(
    phase4_correctness_source_id(),
    "if y then 1 else 2",
  ) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

///|
test "phase4: if-then-else edit in else branch" {
  let parser = @loom.Parser(
    "if x then 1 else 2",
    @lambda.lambda_language,
    source_id=phase4_correctness_source_id(),
  )
  let incr_tree = phase4_apply(parser, 17, 1, "3")
  let full_tree = @lambda.parse(
    phase4_correctness_source_id(),
    "if x then 1 else 3",
  ) catch {
    _ => abort("parse failed")
  }
  inspect(@ast.print_term(incr_tree), content=@ast.print_term(full_tree))
}

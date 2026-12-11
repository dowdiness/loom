// Deterministic differential fuzz tests for incremental parsing.
//
// Oracle:
//   Parser::apply_changes(changes) == full parse of new_source

///|
fn idf_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-imperative-differential-fuzz")
}

///|
fn idf_next_seed(seed : Int32) -> Int32 {
  let a = 1103515245
  let c = 12345
  let m = 2147483647
  (seed * a + c) % m
}

///|
fn idf_clamp(pos : Int32, len : Int32) -> Int32 {
  if pos < 0 {
    0
  } else if pos > len {
    len
  } else {
    pos
  }
}

///|
fn idf_pool(allow_invalid : Bool) -> Array[String] {
  if allow_invalid {
    [
      "x", "y", "z", "0", "1", "2", "if", "then", "else", "=>", ",", "(", ")", "+",
      "-", " ", "@", "#", "$", "]", "[",
    ]
  } else {
    [
      "x", "y", "z", "0", "1", "2", "if", "then", "else", "=>", ",", "(", ")", "+",
      "-", " ",
    ]
  }
}

///|
fn idf_make_fragment(seed : Int32, allow_invalid : Bool) -> String {
  let pool = idf_pool(allow_invalid)
  let mut s = seed
  let mut out = ""
  let count = seed.abs() % 4 + 1
  let pool_len = pool.length()
  for _i = 0; _i < count; _i = _i + 1 {
    s = idf_next_seed(s)
    let idx = s.abs() % pool_len
    out = out + pool[idx]
  }
  out
}

///|
fn idf_make_source(seed : Int32, allow_invalid : Bool) -> String {
  let pool = idf_pool(allow_invalid)
  let mut s = seed
  let mut out = ""
  let count = seed.abs() % 10 + 3
  let pool_len = pool.length()
  for _i = 0; _i < count; _i = _i + 1 {
    s = idf_next_seed(s)
    let idx = s.abs() % pool_len
    out = out + pool[idx]
  }
  out
}

///|
fn idf_random_changes(
  source : String,
  seed : Int32,
  allow_invalid : Bool,
) -> (@text_change.ChangeSet, Int32) {
  let len = source.length()
  let mut s = idf_next_seed(seed)
  let op = s.abs() % 3 // 0 insert, 1 delete, 2 replace
  let frag = idf_make_fragment(s, allow_invalid)
  s = idf_next_seed(s)
  if op == 0 || len == 0 {
    let start = idf_clamp(s.abs() % (len + 1), len)
    let changes = try! @text_change.ChangeSet(source_length=len, changes=[
      @text_change.TextChange::ReplaceRange(start~, delete_len=0, inserted=frag),
    ])
    (changes, s)
  } else {
    let start_raw = s.abs() % (len + 1)
    s = idf_next_seed(s)
    let end_raw = s.abs() % (len + 1)
    let start0 = idf_clamp(start_raw, len)
    let end0 = idf_clamp(end_raw, len)
    let from = if start0 <= end0 { start0 } else { end0 }
    let to = if start0 <= end0 { end0 } else { start0 }
    let inserted = if op == 1 { "" } else { frag }
    let changes = try! @text_change.ChangeSet(source_length=len, changes=[
      @text_change.TextChange::ReplaceRange(
        start=from,
        delete_len=to - from,
        inserted~,
      ),
    ])
    (changes, s)
  }
}

///|
fn idf_assert_incremental_matches_full(
  incremental : @ast.Term,
  full : @ast.Term,
  context : String,
) -> Unit {
  let incremental_str = @ast.print_term(incremental)
  let full_str = @ast.print_term(full)
  if incremental_str != full_str {
    abort(
      "Differential mismatch (" +
      context +
      "): incremental=" +
      incremental_str +
      ", full=" +
      full_str,
    )
  }
}

///|
test "differential-fast: deterministic random edit sequences" {
  let source_id = idf_source_id()
  let mut checked_cases = 0
  for case_i = 0; case_i < 30; case_i = case_i + 1 {
    let mut seed = 17 + case_i * 97
    let mut source = idf_make_source(seed, false)
    let parser = @loom.Parser(source_id, source, @lambda.lambda_language)
    for edit_i = 0; edit_i < 8; edit_i = edit_i + 1 {
      let (changes, next_seed) = idf_random_changes(source, seed, false)
      let snap = try! parser.apply_changes(changes)
      let new_source = snap.source
      let incremental = @lambda.syntax_node_to_term(snap.syntax)
      let (cst, errors) = @lambda.parse_cst(source_id, new_source)
      if errors.length() == 0 {
        let full_term = @lambda.syntax_node_to_term(
          @seam.SyntaxNode::from_cst(cst),
        )
        idf_assert_incremental_matches_full(
          incremental,
          full_term,
          "case=\{case_i}, edit=\{edit_i}, source=\{new_source}",
        )
        checked_cases += 1
      }
      source = new_source
      seed = next_seed
    }
  }
  inspect(checked_cases > 0, content="true")
}

///|
test "differential-fast: malformed input sequences terminate" {
  let source_id = idf_source_id()
  for case_i = 0; case_i < 20; case_i = case_i + 1 {
    let mut seed = 43 + case_i * 131
    let mut source = idf_make_source(seed, true)
    let parser = @loom.Parser(source_id, source, @lambda.lambda_language)
    for _edit_i = 0; _edit_i < 8; _edit_i = _edit_i + 1 {
      let (changes, next_seed) = idf_random_changes(source, seed, true)
      let snap = try! parser.apply_changes(changes)
      let new_source = snap.source
      let incremental = @lambda.syntax_node_to_term(snap.syntax)
      let _ = @ast.print_term(incremental)
      let _ = @lambda.parse_cst(source_id, new_source)
      source = new_source
      seed = next_seed
    }

    // After malformed churn, parser should still recover on valid input.
    let repair = "x + 1"
    let repair_changes = try! @text_change.ChangeSet(
      source_length=source.length(),
      changes=[
        @text_change.TextChange::ReplaceRange(
          start=0,
          delete_len=source.length(),
          inserted=repair,
        ),
      ],
    )
    let repaired_snap = try! parser.apply_changes(repair_changes)
    let repaired = @lambda.syntax_node_to_term(repaired_snap.syntax)
    let full_repaired = try! @lambda.parse(source_id, repair)
    idf_assert_incremental_matches_full(
      repaired,
      full_repaired,
      "repair case=\{case_i}",
    )
  }
}

// ============================================================================
// Source-file grammar differential fuzz tests
// ============================================================================

///|
fn idf_source_file_pool() -> Array[String] {
  [
    "x", "y", "z", "0", "1", "2", "let", " = ", " ", "\n", "(", ")", "+", "-", "if",
    "then", "else",
  ]
}

///|
fn idf_make_source_file_source(seed : Int32) -> String {
  let pool = idf_source_file_pool()
  let mut s = seed
  let mut out = ""
  let count = seed.abs() % 10 + 3
  let pool_len = pool.length()
  for _i = 0; _i < count; _i = _i + 1 {
    s = idf_next_seed(s)
    let idx = s.abs() % pool_len
    out = out + pool[idx]
  }
  out
}

///|
fn idf_source_file_changes(
  source : String,
  seed : Int32,
) -> (@text_change.ChangeSet, Int32) {
  let frag_pool = idf_source_file_pool()
  let len = source.length()
  let mut s = idf_next_seed(seed)
  let op = s.abs() % 3
  s = idf_next_seed(s)
  let frag_count = s.abs() % 3 + 1
  let pool_len = frag_pool.length()
  let mut frag = ""
  for _i = 0; _i < frag_count; _i = _i + 1 {
    s = idf_next_seed(s)
    frag = frag + frag_pool[s.abs() % pool_len]
  }
  s = idf_next_seed(s)
  if op == 0 || len == 0 {
    let start = idf_clamp(s.abs() % (len + 1), len)
    let changes = try! @text_change.ChangeSet(source_length=len, changes=[
      @text_change.TextChange::ReplaceRange(start~, delete_len=0, inserted=frag),
    ])
    (changes, s)
  } else {
    let start_raw = s.abs() % (len + 1)
    s = idf_next_seed(s)
    let end_raw = s.abs() % (len + 1)
    let from = idf_clamp(
      if start_raw <= end_raw {
        start_raw
      } else {
        end_raw
      },
      len,
    )
    let to = idf_clamp(
      if start_raw <= end_raw {
        end_raw
      } else {
        start_raw
      },
      len,
    )
    let inserted = if op == 1 { "" } else { frag }
    let changes = try! @text_change.ChangeSet(source_length=len, changes=[
      @text_change.TextChange::ReplaceRange(
        start=from,
        delete_len=to - from,
        inserted~,
      ),
    ])
    (changes, s)
  }
}

///|
fn idf_assert_source_file_matches_full(
  incr_term : @ast.Term,
  full_cst : @seam.CstNode,
  context : String,
) -> Unit {
  let full_term = @lambda.syntax_node_to_term(
    @seam.SyntaxNode::from_cst(full_cst),
  )
  if incr_term != full_term {
    abort(
      "Source-file differential mismatch (" +
      context +
      "): incremental=" +
      @ast.print_term(incr_term) +
      ", full=" +
      @ast.print_term(full_term),
    )
  }
}

///|
test "differential-fast: source-file grammar deterministic fuzz" {
  let source_id = idf_source_id()
  let mut checked_cases = 0
  for case_i = 0; case_i < 25; case_i = case_i + 1 {
    let mut seed = 53 + case_i * 113
    let mut source = idf_make_source_file_source(seed)
    let parser = @loom.Parser(source_id, source, @lambda.lambda_language)
    for edit_i = 0; edit_i < 8; edit_i = edit_i + 1 {
      let (changes, next_seed) = idf_source_file_changes(source, seed)
      let snap = try! parser.apply_changes(changes)
      let new_source = snap.source
      let incr_term = @lambda.syntax_node_to_term(snap.syntax)
      let (full_cst, full_errors) = @lambda.parse_cst(source_id, new_source)
      if full_errors.length() == 0 {
        idf_assert_source_file_matches_full(
          incr_term,
          full_cst,
          "case=\{case_i}, edit=\{edit_i}, source=\{new_source}",
        )
        checked_cases += 1
      }
      source = new_source
      seed = next_seed
    }
  }
  inspect(checked_cases > 0, content="true")
}

///|
test "differential-long: larger deterministic random edit sequences" {
  let source_id = idf_source_id()
  let mut checked_cases = 0
  for case_i = 0; case_i < 80; case_i = case_i + 1 {
    let mut seed = 101 + case_i * 193
    let mut source = idf_make_source(seed, false)
    let parser = @loom.Parser(source_id, source, @lambda.lambda_language)
    for edit_i = 0; edit_i < 16; edit_i = edit_i + 1 {
      let (changes, next_seed) = idf_random_changes(source, seed, false)
      let snap = try! parser.apply_changes(changes)
      let new_source = snap.source
      let incremental = @lambda.syntax_node_to_term(snap.syntax)
      let (cst, errors) = @lambda.parse_cst(source_id, new_source)
      if errors.length() == 0 {
        let full_term = @lambda.syntax_node_to_term(
          @seam.SyntaxNode::from_cst(cst),
        )
        idf_assert_incremental_matches_full(
          incremental,
          full_term,
          "long case=\{case_i}, edit=\{edit_i}",
        )
        checked_cases += 1
      }
      source = new_source
      seed = next_seed
    }
  }
  inspect(checked_cases > 0, content="true")
}

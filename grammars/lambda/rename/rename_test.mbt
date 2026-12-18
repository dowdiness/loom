// Test fixtures for `plan_rename`. Fixtures are added one-by-one as
// each implementation task lands. See plan file for the fixture list.

///|
fn rename_test_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId::SourceId("lambda-rename-test")
}

///|
fn parse_to_syntax(source : String) -> @seam.SyntaxNode {
  let parser = @reactive.ReactiveParser(
    source,
    @lambda.lambda_language,
    source_id=rename_test_source_id(),
  )
  parser.syntax_tree().read_or_abort()
}

///|
fn def_named(defs : Array[@callers.Def], name : String) -> @callers.Def {
  for d in defs {
    if d.name == name {
      return d
    }
  }
  abort("expected def named " + name)
}

///|
fn def_named_outside_scope(
  defs : Array[@callers.Def],
  name : String,
  excluded : @callers.ScopeId,
) -> @callers.Def {
  for d in defs {
    if d.name == name && !(d.scope == excluded) {
      return d
    }
  }
  abort("expected def named " + name + " outside excluded scope")
}

///|
fn facts_for_test(
  source : String,
) -> (
  @seam.SyntaxNode,
  Array[@callers.Def],
  Array[@callers.Call],
  Array[(@callers.ScopeId, @callers.ScopeId)],
) {
  let parser = @reactive.ReactiveParser(
    source,
    @lambda.lambda_language,
    source_id=rename_test_source_id(),
  )
  let syntax = parser.syntax_tree().read_or_abort()
  let pipeline = @callers.CallersPipeline::from_parser(parser)
  let (defs, calls, enclosing) = pipeline.facts()
  pipeline.dispose()
  (syntax, defs, calls, enclosing)
}

///|
fn setup_pipeline(
  source : String,
) -> (@callers.CallersPipeline, @seam.SyntaxNode) {
  let parser = @reactive.ReactiveParser(
    source,
    @lambda.lambda_language,
    source_id=rename_test_source_id(),
  )
  let pipeline = @callers.CallersPipeline::from_parser(parser)
  let syntax = parser.syntax_tree().read_or_abort()
  (pipeline, syntax)
}

///|
fn diagnostics_have_code(
  diagnostics : Array[@diagnostic.Diagnostic],
  code : String,
) -> Bool {
  for d in diagnostics {
    match d.code() {
      Some(c) => if c.value() == code { return true }
      None => ()
    }
  }
  false
}

///|
fn assert_rename_diagnostic_labels(
  diagnostic : @diagnostic.Diagnostic,
  primary_start : Int32,
  primary_end : Int32,
  secondary_start : Int32,
  secondary_end : Int32,
  secondary_message : String,
) -> Unit raise {
  let source_id = rename_test_source_id()
  inspect(diagnostic.origin().name(), content="rename")
  let labels = diagnostic.labels()
  inspect(labels.length(), content="2")
  inspect(labels[0].style() is @diagnostic.LabelStyle::Primary, content="true")
  inspect(labels[0].message() is None, content="true")
  inspect(labels[0].span().source_id() == source_id, content="true")
  inspect(
    labels[0].span().range().start().value() == primary_start,
    content="true",
  )
  inspect(labels[0].span().range().end().value() == primary_end, content="true")
  inspect(
    labels[1].style() is @diagnostic.LabelStyle::Secondary,
    content="true",
  )
  inspect(labels[1].message() == Some(secondary_message), content="true")
  inspect(labels[1].span().source_id() == source_id, content="true")
  inspect(
    labels[1].span().range().start().value() == secondary_start,
    content="true",
  )
  inspect(
    labels[1].span().range().end().value() == secondary_end,
    content="true",
  )
}

///|
fn edit_starting_at(
  edits : Array[@rename.TextEdit],
  start : Int32,
) -> @rename.TextEdit {
  for e in edits {
    if e.start == start {
      return e
    }
  }
  abort("expected edit starting at " + start.to_string())
}

///|
fn edits_cover_offset(edits : Array[@rename.TextEdit], offset : Int32) -> Bool {
  for e in edits {
    if offset >= e.start && offset < e.end {
      return true
    }
  }
  false
}

///|
test "name_range_of: top-level LetDef identifier" {
  let src = "let foo = bar\n"
  let syntax = parse_to_syntax(src)
  let (defs, _) = @callers.extract_facts(syntax)
  let foo_def = def_named(defs, "foo")
  let (start, end) = @rename.name_range_of(foo_def, syntax)
  inspect(start, content="4")
  inspect(end, content="7")
}

///|
test "name_range_of: lambda parameter identifier" {
  let src = "let id = (x) => x\n"
  let syntax = parse_to_syntax(src)
  let (defs, _) = @callers.extract_facts(syntax)
  let x_def = def_named(defs, "x")
  let (start, end) = @rename.name_range_of(x_def, syntax)
  inspect(start, content="10")
  inspect(end, content="11")
}

///|
test "name_range_of: fn parameter identifier" {
  let src = "fn f(x) { x }\n"
  let syntax = parse_to_syntax(src)
  let (defs, _) = @callers.extract_facts(syntax)
  let x_def = def_named(defs, "x")
  let (start, end) = @rename.name_range_of(x_def, syntax)
  inspect(start, content="5")
  inspect(end, content="6")
}

///|
test "name_range_of: fn parameter can share function name" {
  let src = "fn f(f) { f }\n"
  let syntax = parse_to_syntax(src)
  let (defs, _) = @callers.extract_facts(syntax)
  let target = @rename.locate_target(defs, syntax, 5)
  inspect(target is Some(_), content="true")
  let (start, end) = @rename.name_range_of(target.unwrap(), syntax)
  inspect(start, content="5")
  inspect(end, content="6")
}

///|
test "name_range_of: duplicate fn parameters keep separate ranges" {
  let src = "fn f(x, x) { x }\n"
  let syntax = parse_to_syntax(src)
  let (defs, _) = @callers.extract_facts(syntax)
  let first = @rename.locate_target(defs, syntax, 5)
  inspect(first is Some(_), content="true")
  let (first_start, first_end) = @rename.name_range_of(first.unwrap(), syntax)
  inspect(first_start, content="5")
  inspect(first_end, content="6")
  let second = @rename.locate_target(defs, syntax, 8)
  inspect(second is Some(_), content="true")
  let (second_start, second_end) = @rename.name_range_of(
    second.unwrap(),
    syntax,
  )
  inspect(second_start, content="8")
  inspect(second_end, content="9")
}

///|
test "locate_target: hits top-level LetDef name" {
  let src = "let foo = bar\n"
  let syntax = parse_to_syntax(src)
  let (defs, _) = @callers.extract_facts(syntax)
  let target = @rename.locate_target(defs, syntax, 5)
  inspect(target is Some(_), content="true")
  inspect(target.unwrap().name, content="foo")
}

///|
test "locate_target: hits lambda parameter, not enclosing LetDef" {
  let src = "let id = (x) => x\n"
  let syntax = parse_to_syntax(src)
  let (defs, _) = @callers.extract_facts(syntax)
  let target = @rename.locate_target(defs, syntax, 10)
  inspect(target is Some(_), content="true")
  inspect(target.unwrap().name, content="x")
}

///|
test "locate_target: returns None for whitespace offset" {
  let src = "let foo = bar\n"
  let syntax = parse_to_syntax(src)
  let (defs, _) = @callers.extract_facts(syntax)
  let target = @rename.locate_target(defs, syntax, 3)
  inspect(target is None, content="true")
}

///|
test "resolve_innermost: finds binding in same scope" {
  let (_, defs, _, enclosing) = facts_for_test("let x = a\n")
  let x_def = def_named(defs, "x")
  let result = @rename.resolve_innermost(x_def.scope, "x", defs, enclosing)
  inspect(result is Some(_), content="true")
  inspect(result.unwrap().name, content="x")
}

///|
test "resolve_innermost: walks parent chain" {
  let (_, defs, _, enclosing) = facts_for_test("let x = a\nlet id = (y) => y\n")
  let y_def = def_named(defs, "y")
  let result = @rename.resolve_innermost(y_def.scope, "x", defs, enclosing)
  inspect(result is Some(_), content="true")
  inspect(result.unwrap().name, content="x")
}

///|
test "resolve_innermost: innermost wins" {
  let (_, defs, _, enclosing) = facts_for_test("let x = a\nlet h = (x) => x\n")
  let outer_x = def_named(defs, "x")
  let inner_x = def_named_outside_scope(defs, "x", outer_x.scope)
  let result = @rename.resolve_innermost(inner_x.scope, "x", defs, enclosing)
  inspect(result is Some(_), content="true")
  inspect(result.unwrap().start, content=inner_x.start.to_string())
}

///|
test "resolve_innermost: duplicate fn params use latest slot" {
  let (syntax, defs, _, enclosing) = facts_for_test("fn f(x, x) { x }\n")
  let second_x = @rename.locate_target(defs, syntax, 8).unwrap()
  let result = @rename.resolve_innermost(second_x.scope, "x", defs, enclosing)
  inspect(result is Some(_), content="true")
  inspect(result.unwrap().name_start, content="8")
}

///|
test "resolve_innermost: returns None when no binding visible" {
  let (_, defs, _, enclosing) = facts_for_test("let x = a\n")
  let x_def = def_named(defs, "x")
  let result = @rename.resolve_innermost(x_def.scope, "y", defs, enclosing)
  inspect(result is None, content="true")
}

///|
test "check_sibling_collision: same-scope name match fires" {
  let src = "let f = a\nlet g = b\n"
  let syntax = parse_to_syntax(src)
  let (defs, _) = @callers.extract_facts(syntax)
  let f_def = def_named(defs, "f")
  let result = @rename.check_sibling_collision(
    rename_test_source_id(),
    f_def,
    "g",
    defs,
    syntax,
  )
  inspect(result is Some(_), content="true")
  let diag = result.unwrap()
  inspect(
    diag.severity() is @diagnostic.DiagnosticSeverity::Error,
    content="true",
  )
  assert_rename_diagnostic_labels(diag, 4, 5, 14, 15, "existing binding")
}

///|
test "check_sibling_collision: no collision returns None" {
  let src = "let f = a\nlet g = b\n"
  let syntax = parse_to_syntax(src)
  let (defs, _) = @callers.extract_facts(syntax)
  let f_def = def_named(defs, "f")
  let result = @rename.check_sibling_collision(
    rename_test_source_id(),
    f_def,
    "totally_new",
    defs,
    syntax,
  )
  inspect(result is None, content="true")
}

///|
test "check_sibling_collision: block let may shadow enclosing parameter" {
  let src = "let h = (x) => { let y = a; y }\n"
  let syntax = parse_to_syntax(src)
  let (defs, _) = @callers.extract_facts(syntax)
  let block_y = @rename.locate_target(defs, syntax, 21).unwrap()
  let result = @rename.check_sibling_collision(
    rename_test_source_id(),
    block_y,
    "x",
    defs,
    syntax,
  )
  inspect(result is None, content="true")
}

///|
test "is_strict_ancestor: top scope is ancestor of lambda scope" {
  let (_, defs, _, enclosing) = facts_for_test("let h = (x) => x\n")
  let h_def = def_named(defs, "h")
  let x_def = def_named(defs, "x")
  inspect(
    @rename.is_strict_ancestor(h_def.scope, x_def.scope, enclosing),
    content="true",
  )
}

///|
test "is_strict_ancestor: equal scopes return false" {
  let (_, defs, _, enclosing) = facts_for_test("let h = (x) => x\n")
  let x_def = def_named(defs, "x")
  inspect(
    @rename.is_strict_ancestor(x_def.scope, x_def.scope, enclosing),
    content="false",
  )
}

///|
test "is_strict_ancestor: sibling lambda scopes return false" {
  let (_, defs, _, enclosing) = facts_for_test(
    "let a = (x) => x\nlet b = (y) => y\n",
  )
  let x_def = def_named(defs, "x")
  let y_def = def_named(defs, "y")
  inspect(
    @rename.is_strict_ancestor(x_def.scope, y_def.scope, enclosing),
    content="false",
  )
}

///|
test "check_forward_capture: descendant binding fires" {
  let src = "let h = (f, g) => f g\n"
  let (syntax, defs, calls, enclosing) = facts_for_test(src)
  let h_def = def_named(defs, "h")
  let outer_f = def_named_outside_scope(defs, "f", h_def.scope)
  let result = @rename.check_forward_capture(
    rename_test_source_id(),
    outer_f,
    "g",
    defs,
    calls,
    enclosing,
    syntax,
  )
  inspect(result is Some(_), content="true")
  inspect(
    result.unwrap().severity() is @diagnostic.DiagnosticSeverity::Error,
    content="true",
  )
  assert_rename_diagnostic_labels(
    result.unwrap(),
    9,
    10,
    12,
    13,
    "capturing binding",
  )
}

///|
test "check_forward_capture: no descendant with new_name returns None" {
  let src = "let f = (x) => x\n"
  let (syntax, defs, calls, enclosing) = facts_for_test(src)
  let f_def = def_named(defs, "f")
  let result = @rename.check_forward_capture(
    rename_test_source_id(),
    f_def,
    "totally_new",
    defs,
    calls,
    enclosing,
    syntax,
  )
  inspect(result is None, content="true")
}

///|
test "check_forward_capture: earlier descendant cannot capture later target" {
  let src = "let h = (g) => g\nlet f = a\n"
  let (syntax, defs, calls, enclosing) = facts_for_test(src)
  let f_def = def_named(defs, "f")
  let result = @rename.check_forward_capture(
    rename_test_source_id(),
    f_def,
    "g",
    defs,
    calls,
    enclosing,
    syntax,
  )
  inspect(result is None, content="true")
}

///|
test "check_forward_capture: block-local let can capture edited reference" {
  let src = "let h = (f) => { let g = a; f }\n"
  let (syntax, defs, calls, enclosing) = facts_for_test(src)
  let f_param = def_named(defs, "f")
  let result = @rename.check_forward_capture(
    rename_test_source_id(),
    f_param,
    "g",
    defs,
    calls,
    enclosing,
    syntax,
  )
  inspect(result is Some(_), content="true")
  inspect(
    result.unwrap().severity() is @diagnostic.DiagnosticSeverity::Error,
    content="true",
  )
}

///|
test "check_forward_capture: outer binding does not capture renamed inner references" {
  let src = "let g = a\nlet h = (f) => f\n"
  let (syntax, defs, calls, enclosing) = facts_for_test(src)
  let f_param = def_named(defs, "f")
  let result = @rename.check_forward_capture(
    rename_test_source_id(),
    f_param,
    "g",
    defs,
    calls,
    enclosing,
    syntax,
  )
  inspect(result is None, content="true")
}

///|
test "check_converse_capture: existing call to new_name with target as descendant" {
  let src = "let g = a\nlet h = (f) => f g\n"
  let (syntax, defs, calls, enclosing) = facts_for_test(src)
  let f_param = def_named(defs, "f")
  let result = @rename.check_converse_capture(
    rename_test_source_id(),
    f_param,
    "g",
    calls,
    enclosing,
    syntax,
  )
  inspect(result is Some(_), content="true")
  inspect(
    result.unwrap().severity() is @diagnostic.DiagnosticSeverity::Error,
    content="true",
  )
  assert_rename_diagnostic_labels(
    result.unwrap(),
    27,
    28,
    19,
    20,
    "renamed binding would intercept",
  )
}

///|
test "check_converse_capture: no matching calls returns None" {
  let src = "let f = a\n"
  let (syntax, defs, calls, enclosing) = facts_for_test(src)
  let f_def = def_named(defs, "f")
  let result = @rename.check_converse_capture(
    rename_test_source_id(),
    f_def,
    "totally_new",
    calls,
    enclosing,
    syntax,
  )
  inspect(result is None, content="true")
}

///|
test "check_converse_capture: earlier top-level reference is not captured" {
  let src = "let h = g\nlet f = a\n"
  let (syntax, defs, calls, enclosing) = facts_for_test(src)
  let f_def = def_named(defs, "f")
  let result = @rename.check_converse_capture(
    rename_test_source_id(),
    f_def,
    "g",
    calls,
    enclosing,
    syntax,
  )
  inspect(result is None, content="true")
}

///|
test "check_converse_capture: later top-level reference can be captured" {
  let src = "let f = a\nlet h = g\n"
  let (syntax, defs, calls, enclosing) = facts_for_test(src)
  let f_def = def_named(defs, "f")
  let result = @rename.check_converse_capture(
    rename_test_source_id(),
    f_def,
    "g",
    calls,
    enclosing,
    syntax,
  )
  inspect(result is Some(_), content="true")
}

///|
test "check_shadow: param shadows outer let binding" {
  let src = "let g = a\nlet h = (f) => f\n"
  let (syntax, defs, _, enclosing) = facts_for_test(src)
  let f_param = def_named(defs, "f")
  let result = @rename.check_shadow(
    rename_test_source_id(),
    f_param,
    "g",
    defs,
    enclosing,
    syntax,
  )
  inspect(result is Some(_), content="true")
  inspect(
    result.unwrap().severity() is @diagnostic.DiagnosticSeverity::Warning,
    content="true",
  )
  assert_rename_diagnostic_labels(
    result.unwrap(),
    19,
    20,
    4,
    5,
    "shadowed binding",
  )
}

///|
test "check_shadow: no outer binding returns None" {
  let src = "let h = (f) => f\n"
  let (syntax, defs, _, enclosing) = facts_for_test(src)
  let f_param = def_named(defs, "f")
  let result = @rename.check_shadow(
    rename_test_source_id(),
    f_param,
    "g",
    defs,
    enclosing,
    syntax,
  )
  inspect(result is None, content="true")
}

///|
test "check_shadow: later top-level binding is not visible" {
  let src = "let h = (f) => f\nlet g = a\n"
  let (syntax, defs, _, enclosing) = facts_for_test(src)
  let f_param = def_named(defs, "f")
  let result = @rename.check_shadow(
    rename_test_source_id(),
    f_param,
    "g",
    defs,
    enclosing,
    syntax,
  )
  inspect(result is None, content="true")
}

///|
test "check_shadow: block let shadows enclosing parameter" {
  let src = "let h = (x) => { let y = a; y }\n"
  let (syntax, defs, _, enclosing) = facts_for_test(src)
  let block_y = @rename.locate_target(defs, syntax, 21).unwrap()
  let result = @rename.check_shadow(
    rename_test_source_id(),
    block_y,
    "x",
    defs,
    enclosing,
    syntax,
  )
  inspect(result is Some(_), content="true")
  inspect(
    result.unwrap().severity() is @diagnostic.DiagnosticSeverity::Warning,
    content="true",
  )
}

///|
test "fixture 1 (smoke): top-level let rename, three edits, no diagnostics" {
  let src = "let f = (x) => x\nlet r = f (f y)\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    4,
    "fff",
  )
  inspect(plan.target is Some(_), content="true")
  inspect(plan.target.unwrap().name, content="f")
  inspect(plan.edits.length(), content="3")
  for e in plan.edits {
    inspect(e.new_text, content="fff")
  }
  inspect(plan.diagnostics.length(), content="0")
  pipeline.dispose()
}

///|
test "fixture 2 (sibling collision): rename f -> g when g exists at same scope" {
  let src = "let f = a\nlet g = b\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    4,
    "g",
  )
  inspect(plan.target.unwrap().name, content="f")
  inspect(plan.edits.length() >= 1, content="true")
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.sibling_collision"),
    content="true",
  )
  pipeline.dispose()
}

///|
test "fixture 10 (name-range correctness): edit UTF-16 ranges cover identifiers, not nodes" {
  let src1 = "let foo = bar\n"
  let (pipeline1, syntax1) = setup_pipeline(src1)
  let plan1 = @rename.plan_rename(
    rename_test_source_id(),
    pipeline1,
    src1,
    syntax1,
    5,
    "renamed",
  )
  let def_edit1 = edit_starting_at(plan1.edits, 4)
  inspect(def_edit1.end, content="7")
  pipeline1.dispose()

  let src2 = "let id = (x) => x\n"
  let (pipeline2, syntax2) = setup_pipeline(src2)
  let plan2 = @rename.plan_rename(
    rename_test_source_id(),
    pipeline2,
    src2,
    syntax2,
    10,
    "y",
  )
  let def_edit2 = edit_starting_at(plan2.edits, 10)
  inspect(def_edit2.end, content="11")
  pipeline2.dispose()

  let src3 = "fn f(x) { x }\n"
  let (pipeline3, syntax3) = setup_pipeline(src3)
  let plan3 = @rename.plan_rename(
    rename_test_source_id(),
    pipeline3,
    src3,
    syntax3,
    5,
    "y",
  )
  let def_edit3 = edit_starting_at(plan3.edits, 5)
  inspect(def_edit3.end, content="6")
  pipeline3.dispose()
}

///|
test "fixture 11 (fn repeated name): parameter rename does not edit function name" {
  let src = "fn f(f) { f }\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    5,
    "g",
  )
  inspect(plan.target is Some(_), content="true")
  inspect(plan.target.unwrap().name, content="f")
  inspect(plan.edits.length(), content="2")
  inspect(edits_cover_offset(plan.edits, 3), content="false")
  inspect(edits_cover_offset(plan.edits, 5), content="true")
  inspect(edits_cover_offset(plan.edits, 10), content="true")
  inspect(plan.diagnostics.length(), content="0")
  pipeline.dispose()
}

///|
test "fixture 12 (top-level source order): forward free reference is not rewritten" {
  let src = "let a = f\nlet f = z\nlet b = f\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    14,
    "g",
  )
  inspect(plan.target is Some(_), content="true")
  inspect(plan.target.unwrap().name, content="f")
  inspect(plan.edits.length(), content="2")
  inspect(edits_cover_offset(plan.edits, 8), content="false")
  inspect(edits_cover_offset(plan.edits, 14), content="true")
  inspect(edits_cover_offset(plan.edits, 28), content="true")
  pipeline.dispose()
}

///|
test "fixture 13 (sequential top-level): self-reference is not rewritten" {
  let src = "let f = f\nlet g = f\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    4,
    "fff",
  )
  inspect(plan.target is Some(_), content="true")
  inspect(plan.target.unwrap().name, content="f")
  inspect(plan.edits.length(), content="2")
  inspect(edits_cover_offset(plan.edits, 4), content="true")
  inspect(edits_cover_offset(plan.edits, 8), content="false")
  inspect(edits_cover_offset(plan.edits, 18), content="true")
  inspect(plan.diagnostics.length(), content="0")
  pipeline.dispose()
}

///|
test "fixture 14 (sequential top-level): duplicate name sees previous binding" {
  let src = "let f = a\nlet f = f\nlet g = f\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let first_plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    4,
    "first",
  )
  inspect(first_plan.target is Some(_), content="true")
  inspect(first_plan.edits.length(), content="2")
  inspect(edits_cover_offset(first_plan.edits, 4), content="true")
  inspect(edits_cover_offset(first_plan.edits, 14), content="false")
  inspect(edits_cover_offset(first_plan.edits, 18), content="true")
  inspect(edits_cover_offset(first_plan.edits, 28), content="false")
  let second_plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    14,
    "second",
  )
  inspect(second_plan.target is Some(_), content="true")
  inspect(second_plan.edits.length(), content="2")
  inspect(edits_cover_offset(second_plan.edits, 4), content="false")
  inspect(edits_cover_offset(second_plan.edits, 14), content="true")
  inspect(edits_cover_offset(second_plan.edits, 18), content="false")
  inspect(edits_cover_offset(second_plan.edits, 28), content="true")
  pipeline.dispose()
}

///|
test "fixture 15 (block let): local binding does not edit initializer" {
  let src = "let h = (x) => { let x = x; x }\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    21,
    "y",
  )
  inspect(plan.target is Some(_), content="true")
  inspect(plan.edits.length(), content="2")
  inspect(edits_cover_offset(plan.edits, 9), content="false")
  inspect(edits_cover_offset(plan.edits, 21), content="true")
  inspect(edits_cover_offset(plan.edits, 25), content="false")
  inspect(edits_cover_offset(plan.edits, 28), content="true")
  inspect(plan.diagnostics.length(), content="0")
  pipeline.dispose()
}

///|
test "fixture 16 (block let): unique local binding edits body reference" {
  let src = "let h = (x) => { let y = x; y }\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    21,
    "z",
  )
  inspect(plan.target is Some(_), content="true")
  inspect(plan.edits.length(), content="2")
  inspect(edits_cover_offset(plan.edits, 21), content="true")
  inspect(edits_cover_offset(plan.edits, 28), content="true")
  inspect(plan.diagnostics.length(), content="0")
  pipeline.dispose()
}

///|
test "fixture 17 (block let): local binding does not leak after block" {
  let src = "let h = { let x = a; x } x\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    14,
    "y",
  )
  inspect(plan.target is Some(_), content="true")
  inspect(plan.edits.length(), content="2")
  inspect(edits_cover_offset(plan.edits, 14), content="true")
  inspect(edits_cover_offset(plan.edits, 21), content="true")
  inspect(edits_cover_offset(plan.edits, 25), content="false")
  inspect(plan.diagnostics.length(), content="0")
  pipeline.dispose()
}

///|
test "fixture 18 (fn duplicate params): second parameter is targetable" {
  let src = "fn f(x, x) { x }\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let first_plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    5,
    "y",
  )
  inspect(first_plan.target is Some(_), content="true")
  inspect(first_plan.edits.length(), content="1")
  inspect(edits_cover_offset(first_plan.edits, 5), content="true")
  inspect(edits_cover_offset(first_plan.edits, 8), content="false")
  inspect(edits_cover_offset(first_plan.edits, 13), content="false")
  inspect(first_plan.diagnostics.length(), content="0")
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    8,
    "y",
  )
  inspect(plan.target is Some(_), content="true")
  inspect(plan.edits.length(), content="2")
  inspect(edits_cover_offset(plan.edits, 5), content="false")
  inspect(edits_cover_offset(plan.edits, 8), content="true")
  inspect(edits_cover_offset(plan.edits, 13), content="true")
  inspect(plan.diagnostics.length(), content="0")
  pipeline.dispose()
}

///|
test "fixture 19 (shadow source order): later top-level binding does not warn" {
  let src = "let h = (f) => f\nlet g = a\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    9,
    "g",
  )
  inspect(plan.target is Some(_), content="true")
  inspect(plan.edits.length(), content="2")
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.shadow"),
    content="false",
  )
  pipeline.dispose()
}

///|
test "fixture 20 (converse source order): earlier top ref does not block" {
  let src = "let h = g\nlet f = a\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    14,
    "g",
  )
  inspect(plan.target is Some(_), content="true")
  inspect(plan.edits.length(), content="1")
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.capture"),
    content="false",
  )
  pipeline.dispose()
}

///|
test "fixture 21 (block let shadow): local rename to parameter name is legal" {
  let src = "let h = (x) => { let y = a; y }\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    21,
    "x",
  )
  inspect(plan.target is Some(_), content="true")
  inspect(plan.edits.length(), content="2")
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.sibling_collision"),
    content="false",
  )
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.shadow"),
    content="true",
  )
  pipeline.dispose()
}

///|
test "fixture 22 (forward source order): earlier lambda param does not block" {
  let src = "let h = (g) => g\nlet f = a\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    21,
    "g",
  )
  inspect(plan.target is Some(_), content="true")
  inspect(plan.edits.length(), content="1")
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.capture"),
    content="false",
  )
  pipeline.dispose()
}

///|
test "fixture 23 (block-local forward capture): block let blocks rename" {
  let src = "let h = (f) => { let g = a; f }\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    9,
    "g",
  )
  inspect(plan.target is Some(_), content="true")
  inspect(plan.edits.length(), content="2")
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.capture"),
    content="true",
  )
  pipeline.dispose()
}

///|
test "check_sibling_collision: target is not its own sibling" {
  let src = "let f = a\n"
  let syntax = parse_to_syntax(src)
  let (defs, _) = @callers.extract_facts(syntax)
  let target = def_named(defs, "f")
  inspect(
    @rename.check_sibling_collision(
      rename_test_source_id(),
      target,
      "f",
      defs,
      syntax,
    )
    is None,
    content="true",
  )
}

///|
test "fixture 3 (forward capture): outer f rename to g, inner g intercepts" {
  let src = "let h = (f, g) => f g\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    9,
    "g",
  )
  inspect(plan.target.unwrap().name, content="f")
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.capture"),
    content="true",
  )
  pipeline.dispose()
}

///|
test "fixture 4 (converse capture + shadow): rename param f -> g where outer g exists" {
  let src = "let g = a\nlet h = (f) => f g\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    19,
    "g",
  )
  inspect(plan.target.unwrap().name, content="f")
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.capture"),
    content="true",
  )
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.shadow"),
    content="true",
  )
  pipeline.dispose()
}

///|
test "fixture 5 (shadow only): rename param f -> g, no body reference to g" {
  let src = "let g = a\nlet h = (f) => f\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    19,
    "g",
  )
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.shadow"),
    content="true",
  )
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.capture"),
    content="false",
  )
  pipeline.dispose()
}

///|
test "fixture 6 (sequential top-level): rename f -> fff, self-ref untouched" {
  let src = "let f = (x) => f x\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    4,
    "fff",
  )
  inspect(plan.target.unwrap().name, content="f")
  inspect(plan.edits.length(), content="1")
  inspect(edits_cover_offset(plan.edits, 4), content="true")
  inspect(edits_cover_offset(plan.edits, 12), content="false")
  inspect(plan.diagnostics.length(), content="0")
  pipeline.dispose()
}

///|
test "fixture 7 (fn parameter): rename x -> y in fn f(x) { x }" {
  let src = "fn f(x) { x }\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    5,
    "y",
  )
  inspect(plan.target.unwrap().name, content="x")
  inspect(plan.edits.length(), content="2")
  inspect(plan.diagnostics.length(), content="0")
  pipeline.dispose()
}

///|
test "fixture 8 (no-op): rename f -> f produces single Info diagnostic" {
  let src = "let f = a\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    4,
    "f",
  )
  inspect(plan.edits.length(), content="0")
  inspect(plan.diagnostics.length(), content="1")
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.no_op"),
    content="true",
  )
  inspect(
    plan.diagnostics[0].severity() is @diagnostic.DiagnosticSeverity::Info,
    content="true",
  )
  inspect(plan.diagnostics[0].labels().length(), content="0")
  pipeline.dispose()
}

///|
test "fixture 9 (offset miss): whitespace offset returns no_target diagnostic" {
  let src = "let f = a\n"
  let (pipeline, syntax) = setup_pipeline(src)
  let plan = @rename.plan_rename(
    rename_test_source_id(),
    pipeline,
    src,
    syntax,
    3,
    "fff",
  )
  inspect(plan.target is None, content="true")
  inspect(plan.edits.length(), content="0")
  inspect(
    diagnostics_have_code(plan.diagnostics, "rename.no_target_at_offset"),
    content="true",
  )
  inspect(plan.diagnostics[0].labels().length(), content="0")
  pipeline.dispose()
}

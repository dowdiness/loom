// Tests for the bidirectional type checker.
// Terms are constructed directly (not via convert) to test infer/check in isolation.

///|
/// Test helper: runs `infer_impl` inside a throwaway Derived so accumulator
/// pushes land in a tracked compute frame, then returns both the
/// `TypeResult` and the flat list of pushed diagnostics.
fn infer_with_diags(
  env : TypeEnv,
  term : TypedTerm,
) -> (TypeResult, Array[TypeDiagnostic]) {
  let rt = @incr.Runtime()
  let acc : @incr.Accumulator[TypeDiagnostic] = @incr.Accumulator(rt)
  let ctx : DiagCtx = { def_name: None, diags: Some(acc), }
  let memo = @incr.Derived(rt, () => infer_impl(env, term, ctx))
  let result = memo.read_or_abort()
  let diags = memo.accumulated_peek(acc)
  (result, diags)
}

///|
fn check_with_diags(
  env : TypeEnv,
  term : TypedTerm,
  expected : Type,
) -> (TypeResult, Array[TypeDiagnostic]) {
  let rt = @incr.Runtime()
  let acc : @incr.Accumulator[TypeDiagnostic] = @incr.Accumulator(rt)
  let ctx : DiagCtx = { def_name: None, diags: Some(acc), }
  let memo = @incr.Derived(rt, () => check_impl(env, term, expected, ctx))
  let result = memo.read_or_abort()
  let diags = memo.accumulated_peek(acc)
  (result, diags)
}

///|
test "convert Int" {
  let term = @ast.Term::Int(42)
  let result = convert(term)
  inspect(result, content="Int(42)")
}

///|
test "convert Lam (no annotation)" {
  let term = @ast.Term::Lam("x", @ast.Term::Int(1))
  let result = convert(term)
  inspect(result, content="Lam(\"x\", None, Int(1))")
}

///|
test "convert Module" {
  let defs : Array[(@ast.VarName, @ast.Term)] = [("a", @ast.Term::Int(1))]
  let term = @ast.Term::Module(
    ReadOnlyArray::from_array(defs),
    @ast.Term::Var("a"),
  )
  let result = convert(term)
  inspect(
    result,
    content=(
      #|Module(<ReadOnlyArray: [("a", Int(1))]>, Var("a"))
    ),
  )
}

///|
test "convert standalone LetDef is not a program form" {
  let term = @ast.Term::LetDef("a", @ast.Term::Int(1))
  let result = convert(term)
  inspect(result, content="Error(\"standalone let definition: a\")")
}

///|
test "infer Int literal" {
  let result = infer(TypeEnv::Empty, TypedTerm::Int(42))
  inspect(result.typ, content="Int")
  inspect(result.had_error, content="false")
}

///|
test "infer Unit" {
  let result = infer(TypeEnv::Empty, TypedTerm::Unit)
  inspect(result.typ, content="Unit")
  inspect(result.had_error, content="false")
}

///|
test "infer Var bound" {
  let env = TypeEnv::Empty.bind("x", TInt)
  let result = infer(env, TypedTerm::Var("x"))
  inspect(result.typ, content="Int")
  inspect(result.had_error, content="false")
}

///|
test "infer Var unbound" {
  let (result, diags) = infer_with_diags(TypeEnv::Empty, TypedTerm::Var("x"))
  inspect(result.typ, content="<error>")
  inspect(result.had_error, content="true")
  inspect(diags.length(), content="1")
  inspect(diags[0].message, content="unbound variable: x")
}

///|
test "infer annotated lambda" {
  let body = TypedTerm::Bop(
    @ast.Bop::Plus,
    TypedTerm::Var("x"),
    TypedTerm::Int(1),
  )
  let term = TypedTerm::Lam("x", Some(TInt), body)
  let result = infer(TypeEnv::Empty, term)
  inspect(result.typ, content="Int -> Int")
  inspect(result.had_error, content="false")
}

///|
test "infer unannotated lambda fails" {
  let term = TypedTerm::Lam("x", None, TypedTerm::Var("x"))
  let (result, diags) = infer_with_diags(TypeEnv::Empty, term)
  inspect(result.typ, content="<error>")
  inspect(result.had_error, content="true")
  inspect(diags.length(), content="1")
  inspect(diags[0].message, content="missing type annotation")
}

///|
test "infer application" {
  // ((x:Int) => x + 1) 5
  let body = TypedTerm::Bop(
    @ast.Bop::Plus,
    TypedTerm::Var("x"),
    TypedTerm::Int(1),
  )
  let f = TypedTerm::Lam("x", Some(TInt), body)
  let term = TypedTerm::App(f, TypedTerm::Int(5))
  let result = infer(TypeEnv::Empty, term)
  inspect(result.typ, content="Int")
  inspect(result.had_error, content="false")
}

///|
test "infer application of non-function" {
  let term = TypedTerm::App(TypedTerm::Int(5), TypedTerm::Int(3))
  let (result, diags) = infer_with_diags(TypeEnv::Empty, term)
  inspect(result.typ, content="<error>")
  inspect(result.had_error, content="true")
  inspect(diags.length(), content="1")
  inspect(diags[0].message, content="not a function: got Int")
}

///|
test "infer binary op" {
  let term = TypedTerm::Bop(
    @ast.Bop::Plus,
    TypedTerm::Int(1),
    TypedTerm::Int(2),
  )
  let result = infer(TypeEnv::Empty, term)
  inspect(result.typ, content="Int")
  inspect(result.had_error, content="false")
}

///|
test "infer binary op with wrong type" {
  let term = TypedTerm::Bop(@ast.Bop::Plus, TypedTerm::Unit, TypedTerm::Int(2))
  let (result, diags) = infer_with_diags(TypeEnv::Empty, term)
  inspect(result.typ, content="Int")
  inspect(result.had_error, content="true")
  inspect(diags.length(), content="1")
  inspect(diags[0].message, content="expected Int, got Unit")
}

///|
test "infer if expression" {
  // if 1 then 2 else 3
  let term = TypedTerm::If(
    TypedTerm::Int(1),
    TypedTerm::Int(2),
    TypedTerm::Int(3),
  )
  let result = infer(TypeEnv::Empty, term)
  inspect(result.typ, content="Int")
  inspect(result.had_error, content="false")
}

///|
test "infer if with wrong condition type" {
  // if Unit then 2 else 3
  let term = TypedTerm::If(
    TypedTerm::Unit,
    TypedTerm::Int(2),
    TypedTerm::Int(3),
  )
  let (result, diags) = infer_with_diags(TypeEnv::Empty, term)
  inspect(result.had_error, content="true")
  inspect(diags.length(), content="1")
  inspect(diags[0].message, content="expected Int, got Unit")
}

///|
test "infer Hole suppresses cascading" {
  // The hole itself emits one diagnostic; nothing else should cascade
  let (result, diags) = infer_with_diags(TypeEnv::Empty, TypedTerm::Hole(0))
  inspect(result.typ, content="<error>")
  inspect(result.had_error, content="true")
  inspect(diags.length(), content="1")
  inspect(diags[0].message, content="incomplete expression")
}

///|
test "error propagation: app of hole" {
  // (hole 5) — function is a hole, should not add a second "not a function" diagnostic
  let term = TypedTerm::App(TypedTerm::Hole(0), TypedTerm::Int(5))
  let (result, diags) = infer_with_diags(TypeEnv::Empty, term)
  inspect(result.typ, content="<error>")
  inspect(result.had_error, content="true")
  // Exactly one diagnostic from the hole, no secondary "not a function"
  inspect(diags.length(), content="1")
}

///|
test "error propagation: ill-typed fn AND ill-typed arg still emits arg diags" {
  // Function position has its own error (unbound var) AND the argument
  // subtree contains real errors too (another unbound var inside a Bop).
  // The ill-typed-fn branch must still recurse into `arg` so its
  // diagnostics surface, while suppressing the secondary
  // "not a function" message that would otherwise double up.
  let term = TypedTerm::App(
    TypedTerm::Var("unbound_fn"),
    TypedTerm::Bop(
      @ast.Bop::Plus,
      TypedTerm::Var("unbound_arg"),
      TypedTerm::Int(1),
    ),
  )
  let (result, diags) = infer_with_diags(TypeEnv::Empty, term)
  inspect(result.typ, content="<error>")
  inspect(result.had_error, content="true")
  // One diag from fn, one from arg subtree; no "not a function".
  inspect(diags.length(), content="2")
  let messages = diags.map(fn(d) { d.message })
  inspect(messages[0], content="unbound variable: unbound_fn")
  inspect(messages[1], content="unbound variable: unbound_arg")
  // Verify no "not a function" anywhere.
  let any_nfn = messages.iter().any(fn(m) { m.contains("not a function") })
  inspect(any_nfn, content="false")
}

///|
test "check mode: unannotated lambda gets type from context" {
  // check ((x) => x) against Int -> Int
  let term = TypedTerm::Lam("x", None, TypedTerm::Var("x"))
  let result = check(TypeEnv::Empty, term, TArrow(TInt, TInt))
  inspect(result.typ, content="Int -> Int")
  inspect(result.had_error, content="false")
}

///|
test "check mode: annotation mismatch" {
  // ((x:Unit) => x) checked against Int -> Int — annotation says Unit, expected Int
  let term = TypedTerm::Lam("x", Some(TUnit), TypedTerm::Var("x"))
  let (result, diags) = check_with_diags(
    TypeEnv::Empty,
    term,
    TArrow(TInt, TInt),
  )
  inspect(result.had_error, content="true")
  inspect(diags.length(), content="1")
  inspect(
    diags[0].message,
    content="annotation mismatch: expected Int, got Unit",
  )
}

///|
test "Show Type: arrow parenthesization" {
  // (Int -> Int) -> Int should display as "(Int -> Int) -> Int"
  let t = Type::TArrow(Type::TArrow(Type::TInt, Type::TInt), Type::TInt)
  inspect(t, content="(Int -> Int) -> Int")
}

///|
test "Show Type: right-associative arrow" {
  // Int -> Int -> Int displays as "Int -> Int -> Int"
  let t = Type::TArrow(Type::TInt, Type::TArrow(Type::TInt, Type::TInt))
  inspect(t, content="Int -> Int -> Int")
}

///|
test "Show TypeDiagnostic: with def_name" {
  let d : TypeDiagnostic = {
    message: "type error",
    def_name: Some("foo"),
    range: None,
  }
  inspect(d, content="type error (in foo)")
}

///|
test "Show TypeDiagnostic: without def_name" {
  let d : TypeDiagnostic = {
    message: "type error",
    def_name: None,
    range: None,
  }
  inspect(d, content="type error")
}

///|
test "TypeEnv lookup: shadowing" {
  let env = TypeEnv::Empty.bind("x", TInt).bind("x", TUnit)
  debug_inspect(
    env.lookup("x"),
    content=(
      #|Some(TUnit)
    ),
  )
}

///|
test "infer module" {
  // let a = 1 in a
  let defs : Array[(String, TypedTerm)] = [("a", TypedTerm::Int(1))]
  let term = TypedTerm::Module(
    ReadOnlyArray::from_array(defs),
    TypedTerm::Var("a"),
  )
  let result = infer(TypeEnv::Empty, term)
  inspect(result.typ, content="Int")
  inspect(result.had_error, content="false")
}

// --- Resolution tests ---

///|
test "resolve: bound variable stays Var" {
  // Module with def a=1, body=a → a is bound
  let term = TypedTerm::Module([("a", TypedTerm::Int(1))], TypedTerm::Var("a"))
  let resolved = resolve_typed(term)
  inspect(resolved.body, content="Var(\"a\")")
}

///|
test "resolve: free variable becomes Unbound" {
  // Module with no defs, body=x → x is free
  let term = TypedTerm::Module([], TypedTerm::Var("x"))
  let resolved = resolve_typed(term)
  inspect(resolved.body, content="Unbound(\"x\")")
}

///|
test "resolve: module sequential scoping" {
  // Module: def a = 1, def b = a, body = b
  // In def b, a is in scope. In body, both a and b are in scope.
  let term = TypedTerm::Module(
    [("a", TypedTerm::Int(1)), ("b", TypedTerm::Var("a"))],
    TypedTerm::Var("b"),
  )
  let resolved = resolve_typed(term)
  // def b's body sees a as bound
  inspect(resolved.defs[1].1, content="Var(\"a\")")
  // body sees b as bound
  inspect(resolved.body, content="Var(\"b\")")
}

///|
test "resolve: def body cannot see later defs" {
  // Module: def a = b, def b = 1, body = a
  // In def a, b is NOT yet in scope → becomes Unbound
  let term = TypedTerm::Module(
    [("a", TypedTerm::Var("b")), ("b", TypedTerm::Int(1))],
    TypedTerm::Var("a"),
  )
  let resolved = resolve_typed(term)
  inspect(resolved.defs[0].1, content="Unbound(\"b\")")
}

///|
test "resolve: lambda binds variable" {
  // (x) => x  with no outer scope — x is bound by the lambda
  let term = TypedTerm::Lam("x", None, TypedTerm::Var("x"))
  let resolved = resolve_typed(term)
  inspect(resolved.body, content="Lam(\"x\", None, Var(\"x\"))")
}

///|
test "resolve: non-module term" {
  // Bare expression resolves with empty scope
  let term = TypedTerm::App(TypedTerm::Var("f"), TypedTerm::Int(1))
  let resolved = resolve_typed(term)
  // f is unbound since there's no module scope
  inspect(resolved.body, content="App(Unbound(\"f\"), Int(1))")
  inspect(resolved.defs.length(), content="0")
}

// --- Incremental pipeline tests ---

///|
test "incremental: basic typecheck through pipeline" {
  // Module: def f = (x : Int) => x + 1, body = f 5
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  let module_term = TypedTerm::Module(
    [
      (
        "f",
        TypedTerm::Lam(
          "x",
          Some(TInt),
          TypedTerm::Bop(@ast.Bop::Plus, TypedTerm::Var("x"), TypedTerm::Int(1)),
        ),
      ),
    ],
    TypedTerm::App(TypedTerm::Var("f"), TypedTerm::Int(5)),
  )
  let term_input = scope.input(module_term, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let result_memo = build_typecheck_pipeline(rt, scope, term_memo)
  let result = result_memo.read().unwrap()
  // f : Int -> Int
  inspect(result.def_types[0].0, content="f")
  inspect(result.def_types[0].1.typ, content="Int -> Int")
  inspect(result.def_types[0].1.had_error, content="false")
  // body: f 5 : Int
  inspect(result.body_type.typ, content="Int")
  inspect(result.body_type.had_error, content="false")
  inspect(result.all_diagnostics.length(), content="0")
  scope.dispose()
}

///|
test "incremental: source unchanged = cache hit" {
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  let module_term = TypedTerm::Module(
    [("a", TypedTerm::Int(42))],
    TypedTerm::Var("a"),
  )
  let term_input = scope.input(module_term, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let result_memo = build_typecheck_pipeline(rt, scope, term_memo)
  let r1 = result_memo.read().unwrap()
  let r2 = result_memo.read().unwrap()
  inspect(r1 == r2, content="true")
  scope.dispose()
}

///|
test "incremental: edit def body triggers recomputation" {
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  // Initially: def a = 1, body = a
  let module_term1 = TypedTerm::Module(
    [("a", TypedTerm::Int(1))],
    TypedTerm::Var("a"),
  )
  let term_input = scope.input(module_term1, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let result_memo = build_typecheck_pipeline(rt, scope, term_memo)
  let r1 = result_memo.read().unwrap()
  inspect(r1.body_type.typ, content="Int")
  // Now change def a's body to Unit
  let module_term2 = TypedTerm::Module(
    [("a", TypedTerm::Unit)],
    TypedTerm::Var("a"),
  )
  term_input.set(module_term2)
  let r2 = result_memo.read().unwrap()
  inspect(r2.body_type.typ, content="Unit")
  inspect(r2.def_types[0].1.typ, content="Unit")
  scope.dispose()
}

///|
test "incremental: structural change rebuilds scope" {
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  // Initially: def a = 1, body = a
  let module_term1 = TypedTerm::Module(
    [("a", TypedTerm::Int(1))],
    TypedTerm::Var("a"),
  )
  let term_input = scope.input(module_term1, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let result_memo = build_typecheck_pipeline(rt, scope, term_memo)
  let r1 = result_memo.read().unwrap()
  inspect(r1.def_types.length(), content="1")
  // Now change to two defs: def a = 1, def b = a, body = b
  let module_term2 = TypedTerm::Module(
    [("a", TypedTerm::Int(1)), ("b", TypedTerm::Var("a"))],
    TypedTerm::Var("b"),
  )
  term_input.set(module_term2)
  let r2 = result_memo.read().unwrap()
  inspect(r2.def_types.length(), content="2")
  inspect(r2.def_types[0].0, content="a")
  inspect(r2.def_types[1].0, content="b")
  inspect(r2.body_type.typ, content="Int")
  scope.dispose()
}

///|
test "incremental: empty module" {
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  let module_term = TypedTerm::Module([], TypedTerm::Int(42))
  let term_input = scope.input(module_term, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let result_memo = build_typecheck_pipeline(rt, scope, term_memo)
  let result = result_memo.read().unwrap()
  inspect(result.def_types.length(), content="0")
  inspect(result.body_type.typ, content="Int")
  inspect(result.all_diagnostics.length(), content="0")
  scope.dispose()
}

///|
test "incremental: diagnostics propagate through pipeline" {
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  // def a = (x) => x (unannotated lambda → error), body = a
  let module_term = TypedTerm::Module(
    [("a", TypedTerm::Lam("x", None, TypedTerm::Var("x")))],
    TypedTerm::Var("a"),
  )
  let term_input = scope.input(module_term, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let result_memo = build_typecheck_pipeline(rt, scope, term_memo)
  let result = result_memo.read().unwrap()
  inspect(result.def_types[0].1.had_error, content="true")
  // Diagnostics should be tagged with def name
  inspect(result.all_diagnostics.length() > 0, content="true")
  debug_inspect(result.all_diagnostics[0].def_name, content="Some(\"a\")")
  scope.dispose()
}

///|
test "incremental: editing one def updates only that def's diagnostics" {
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  // Two defs; `a` is ill-typed (unannotated lambda), `b` is well-typed.
  let ill_a = TypedTerm::Lam("x", None, TypedTerm::Var("x"))
  let ok_a = TypedTerm::Int(1)
  let ok_b = TypedTerm::Int(2)
  let module_v1 = TypedTerm::Module(
    [("a", ill_a), ("b", ok_b)],
    TypedTerm::Var("b"),
  )
  let term_input = scope.input(module_v1, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let result_memo = build_typecheck_pipeline(rt, scope, term_memo)
  let r1 = result_memo.read().unwrap()
  inspect(r1.all_diagnostics.length(), content="1")
  debug_inspect(r1.all_diagnostics[0].def_name, content="Some(\"a\")")
  // Fix `a` — diagnostic should disappear. Same def names, no rebuild.
  let module_v2 = TypedTerm::Module(
    [("a", ok_a), ("b", ok_b)],
    TypedTerm::Var("b"),
  )
  term_input.set(module_v2)
  let r2 = result_memo.read().unwrap()
  inspect(r2.all_diagnostics.length(), content="0")
  // Break `b` — only `b`'s diagnostic should surface.
  let ill_b = TypedTerm::Lam("y", None, TypedTerm::Var("y"))
  let module_v3 = TypedTerm::Module(
    [("a", ok_a), ("b", ill_b)],
    TypedTerm::Var("b"),
  )
  term_input.set(module_v3)
  let r3 = result_memo.read().unwrap()
  inspect(r3.all_diagnostics.length(), content="1")
  debug_inspect(r3.all_diagnostics[0].def_name, content="Some(\"b\")")
  scope.dispose()
}

///|
/// Incremental name resolution: editing one def's body must only invalidate
/// that def's `resolve_memo`. Other defs' resolve results must backdate
/// (same `changed_at` after the edit as before).
test "incremental: per-def resolve — body edit invalidates only that def's resolve_memo" {
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  // Three defs: a = 1, b = 2, c = a (Var reference to a)
  let v1 = TypedTerm::Module(
    [
      ("a", TypedTerm::Int(1)),
      ("b", TypedTerm::Int(2)),
      ("c", TypedTerm::Var("a")),
    ],
    TypedTerm::Var("c"),
  )
  let term_input = scope.input(v1, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let (result_memo, state) = build_typecheck_pipeline_internal(
    rt, scope, term_memo,
  )
  let _ = result_memo.read().unwrap()
  // Baseline changed_at for each def's resolve_memo and the body slot.
  let ca0_before = state.resolve_memos[0].changed_at()
  let ca1_before = state.resolve_memos[1].changed_at()
  let ca2_before = state.resolve_memos[2].changed_at()
  let body_rm = state.body_resolve_memo.unwrap()
  let ca_body_before = body_rm.changed_at()
  // Edit only def[1] (b)'s body: 2 → 3. Same names, no structural rebuild.
  let v2 = TypedTerm::Module(
    [
      ("a", TypedTerm::Int(1)),
      ("b", TypedTerm::Int(3)), // ← changed
      ("c", TypedTerm::Var("a")),
    ],
    TypedTerm::Var("c"),
  )
  term_input.set(v2)
  let _ = result_memo.read().unwrap()
  let ca0_after = state.resolve_memos[0].changed_at()
  let ca1_after = state.resolve_memos[1].changed_at()
  let ca2_after = state.resolve_memos[2].changed_at()
  let ca_body_after = body_rm.changed_at()
  // Only def[1]'s resolve_memo should have a newer changed_at; the body
  // slot was untouched, so it must backdate.
  inspect(ca0_before == ca0_after, content="true")
  inspect(ca1_before == ca1_after, content="false")
  inspect(ca2_before == ca2_after, content="true")
  inspect(ca_body_before == ca_body_after, content="true")
  scope.dispose()
}

///|
/// Symmetric to the def-edit test above: editing the module body must
/// invalidate only `body_resolve_memo`, leaving every def's resolve
/// result backdated.
test "incremental: per-def resolve — body edit invalidates only body_resolve_memo" {
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  // def a = 1, body = a
  let v1 = TypedTerm::Module([("a", TypedTerm::Int(1))], TypedTerm::Var("a"))
  let term_input = scope.input(v1, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let (result_memo, state) = build_typecheck_pipeline_internal(
    rt, scope, term_memo,
  )
  let _ = result_memo.read().unwrap()
  let ca_def_before = state.resolve_memos[0].changed_at()
  let body_rm = state.body_resolve_memo.unwrap()
  let ca_body_before = body_rm.changed_at()
  // Edit only the body: Var("a") → Int(99). Def is unchanged.
  let v2 = TypedTerm::Module([("a", TypedTerm::Int(1))], TypedTerm::Int(99))
  term_input.set(v2)
  let _ = result_memo.read().unwrap()
  let ca_def_after = state.resolve_memos[0].changed_at()
  let ca_body_after = body_rm.changed_at()
  // Def backdates (raw body unchanged); body_resolve_memo advances.
  inspect(ca_def_before == ca_def_after, content="true")
  inspect(ca_body_before == ca_body_after, content="false")
  scope.dispose()
}

///|
/// Resolve-level backdate: if a raw edit leaves the *resolved* form
/// structurally equal (e.g. `Var("x")` with no `x` in env both
/// rewrites to `Unbound("x")`, and a direct `Unbound("x")` is already
/// in that form), the producing `resolve_memo` recomputes but its
/// `changed_at` stays put — downstream `type_memo` skips its own work.
test "incremental: per-def resolve — raw differs, resolved form equal, resolve_memo backdates" {
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  // def a = Var("unknown"); no binding for "unknown" exists, so
  // resolve_walk rewrites Var → Unbound.
  let v1 = TypedTerm::Module(
    [("a", TypedTerm::Var("unknown"))],
    TypedTerm::Int(0),
  )
  let term_input = scope.input(v1, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let (result_memo, state) = build_typecheck_pipeline_internal(
    rt, scope, term_memo,
  )
  let _ = result_memo.read().unwrap()
  let ca_before = state.resolve_memos[0].changed_at()
  // Rewrite the raw body: Var("unknown") → Unbound("unknown"). The raw
  // TypedTerm variants differ, but resolve_walk on both with an empty env
  // produces the same
  // Unbound("unknown"). Resolve_memo recomputes and backdates via
  // TypedTerm Eq — no cascade to type_memo.
  let v2 = TypedTerm::Module(
    [("a", TypedTerm::Unbound("unknown"))],
    TypedTerm::Int(0),
  )
  term_input.set(v2)
  let _ = result_memo.read().unwrap()
  let ca_after = state.resolve_memos[0].changed_at()
  // resolve_memos[0].changed_at stayed the same despite its raw input
  // receiving a different value — proving TypedTerm-Eq-backdating kicked in.
  inspect(ca_before == ca_after, content="true")
  scope.dispose()
}

// --- DerivedMap index tests ---

///|
test "DerivedMap: query by DefId" {
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  let module_term = TypedTerm::Module(
    [
      (
        "f",
        TypedTerm::Lam(
          "x",
          Some(TInt),
          TypedTerm::Bop(@ast.Bop::Plus, TypedTerm::Var("x"), TypedTerm::Int(1)),
        ),
      ),
      (
        "g",
        TypedTerm::Lam(
          "y",
          Some(TInt),
          TypedTerm::App(TypedTerm::Var("f"), TypedTerm::Var("y")),
        ),
      ),
    ],
    TypedTerm::App(TypedTerm::Var("g"), TypedTerm::Int(3)),
  )
  let term_input = scope.input(module_term, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let (result_memo, index) = build_typecheck_pipeline_with_index(
    rt, scope, term_memo,
  )
  // Force computation
  let _result = result_memo.read().unwrap()
  // Query f by DefId
  let f_id = index.intern_table.intern({ name: "f", })
  let f_type = index.derived_map.read_or_abort(f_id)
  inspect(f_type.typ, content="Int -> Int")
  // Query g by DefId
  let g_id = index.intern_table.intern({ name: "g", })
  let g_type = index.derived_map.read_or_abort(g_id)
  inspect(g_type.typ, content="Int -> Int")
  scope.dispose()
}

///|
test "DerivedMap: cache hit for stable DefId after edit" {
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  // Module with def f = (x : Int) => x
  let module_term1 = TypedTerm::Module(
    [("f", TypedTerm::Lam("x", Some(TInt), TypedTerm::Var("x")))],
    TypedTerm::App(TypedTerm::Var("f"), TypedTerm::Int(1)),
  )
  let term_input = scope.input(module_term1, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let (result_memo, index) = build_typecheck_pipeline_with_index(
    rt, scope, term_memo,
  )
  let _r1 = result_memo.read().unwrap()
  let f_id = index.intern_table.intern({ name: "f", })
  let f_type1 = index.derived_map.read_or_abort(f_id)
  inspect(f_type1.typ, content="Int -> Int")
  // Edit body but keep same type result (x+1 still Int -> Int)
  let module_term2 = TypedTerm::Module(
    [
      (
        "f",
        TypedTerm::Lam(
          "x",
          Some(TInt),
          TypedTerm::Bop(@ast.Bop::Plus, TypedTerm::Var("x"), TypedTerm::Int(1)),
        ),
      ),
    ],
    TypedTerm::App(TypedTerm::Var("f"), TypedTerm::Int(1)),
  )
  term_input.set(module_term2)
  let _r2 = result_memo.read().unwrap()
  let f_type2 = index.derived_map.read_or_abort(f_id)
  inspect(f_type2.typ, content="Int -> Int")
  scope.dispose()
}

///|
/// Duplicate top-level names collapse onto a single `InternId` (name is
/// the only identity key). To avoid silently aliasing a cached `DefId`
/// into a later shadowing declaration's slot, `rebuild_chain` keeps the
/// FIRST occurrence in `name_to_idx` and emits a "duplicate top-level
/// definition: X" diagnostic for each additional occurrence.
test "DerivedMap: duplicate def names diagnose and keep first-wins lookup" {
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  // Two defs named `a`: the first types to `Int`, the second to
  // `Int -> Int`. Under the pre-fix last-wins rule, `derived_map.read_or_abort(a_id)`
  // would return `Int -> Int` and alias the cached DefId; under first-
  // wins it must return `Int`.
  let module_term = TypedTerm::Module(
    [
      ("a", TypedTerm::Int(1)),
      ("a", TypedTerm::Lam("x", Some(TInt), TypedTerm::Var("x"))),
      ("b", TypedTerm::Int(2)),
    ],
    TypedTerm::Var("b"),
  )
  let term_input = scope.input(module_term, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let (result_memo, index) = build_typecheck_pipeline_with_index(
    rt, scope, term_memo,
  )
  let result = result_memo.read().unwrap()
  // `a` routes to the first occurrence (Int), not the shadowing lambda.
  let a_id = index.intern_table.intern({ name: "a", })
  inspect(index.derived_map.read_or_abort(a_id).typ, content="Int")
  let b_id = index.intern_table.intern({ name: "b", })
  inspect(index.derived_map.read_or_abort(b_id).typ, content="Int")
  // Exactly one duplicate diagnostic for the second `a`; tagged with
  // its def name so hover/outline consumers can surface it.
  let dup_messages = result.all_diagnostics
    .iter()
    .filter(fn(d) { d.message.contains("duplicate top-level definition") })
    .collect()
  inspect(dup_messages.length(), content="1")
  debug_inspect(dup_messages[0].def_name, content="Some(\"a\")")
  scope.dispose()
}

///|
test "DerivedMap: lookup of unknown def name returns error sentinel" {
  // The DerivedMap compute closure routes `name` through `name_to_idx`.
  // An InternId for a name that is not in the current module hits the
  // `None` arm and returns an error result rather than aliasing into some
  // other slot. This replaces the old positional guard, which was needed
  // only while `DefEntry` hashed on `(name, encounter_order)`.
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  let module_term = TypedTerm::Module(
    [
      ("a", TypedTerm::Int(1)),
      ("b", TypedTerm::Lam("x", Some(TInt), TypedTerm::Var("x"))),
    ],
    TypedTerm::Var("b"),
  )
  let term_input = scope.input(module_term, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let (result_memo, index) = build_typecheck_pipeline_with_index(
    rt, scope, term_memo,
  )
  let _r1 = result_memo.read().unwrap()
  // Known names resolve.
  let a_id = index.intern_table.intern({ name: "a", })
  inspect(index.derived_map.read_or_abort(a_id).typ, content="Int")
  let b_id = index.intern_table.intern({ name: "b", })
  inspect(index.derived_map.read_or_abort(b_id).typ, content="Int -> Int")
  // Name not in the module (never defined) → error sentinel. The
  // InternId is fresh, so DerivedMap creates a new internal derived cell
  // whose compute function falls through the `None` branch.
  let bogus_id = index.intern_table.intern({ name: "c", })
  let bogus_result = index.derived_map.read_or_abort(bogus_id)
  inspect(bogus_result.typ, content="<error>")
  inspect(bogus_result.had_error, content="true")
  scope.dispose()
}

///|
/// Stable DefId across position-0 insertion: DefIds minted for defs `b` and
/// `c` from the pre-edit module must still resolve to the correct
/// (new-position) type_memo results after a new def is prepended at
/// position 0. `DefEntry` hashes on `name` only, so re-interning returns
/// the same `InternId`; the DerivedMap compute closure routes via
/// `PipelineState::name_to_idx` to find the new slot.
test "DerivedMap: DefId stays stable after prepending a def at position 0" {
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  // v1: [a = 1, b : Int -> Int, c : Int]
  let b_lam = TypedTerm::Lam(
    "x",
    Some(TInt),
    TypedTerm::Bop(@ast.Bop::Plus, TypedTerm::Var("x"), TypedTerm::Int(1)),
  )
  let module_v1 = TypedTerm::Module(
    [
      ("a", TypedTerm::Int(1)),
      ("b", b_lam),
      ("c", TypedTerm::App(TypedTerm::Var("b"), TypedTerm::Int(2))),
    ],
    TypedTerm::Var("c"),
  )
  let term_input = scope.input(module_v1, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let (result_memo, index) = build_typecheck_pipeline_with_index(
    rt, scope, term_memo,
  )
  let _r1 = result_memo.read().unwrap()
  // Cache IDs for b and c under v1's positions.
  let b_id = index.intern_table.intern({ name: "b", })
  let c_id = index.intern_table.intern({ name: "c", })
  inspect(index.derived_map.read_or_abort(b_id).typ, content="Int -> Int")
  inspect(index.derived_map.read_or_abort(c_id).typ, content="Int")
  // v2: prepend z at position 0 → [z, a, b, c]. Same b and c bodies; b and
  // c's new indices are 2 and 3 respectively.
  let module_v2 = TypedTerm::Module(
    [
      ("z", TypedTerm::Int(99)),
      ("a", TypedTerm::Int(1)),
      ("b", b_lam),
      ("c", TypedTerm::App(TypedTerm::Var("b"), TypedTerm::Int(2))),
    ],
    TypedTerm::Var("c"),
  )
  term_input.set(module_v2)
  let _r2 = result_memo.read().unwrap()
  // The original b_id and c_id (minted under v1 positions) still resolve
  // to the right types. `DefEntry` hashes on `name` only, so re-interning
  // returns the same `InternId`; the DerivedMap routes the lookup through
  // `name_to_idx` to the new slot.
  inspect(index.derived_map.read_or_abort(b_id).typ, content="Int -> Int")
  inspect(index.derived_map.read_or_abort(c_id).typ, content="Int")
  scope.dispose()
}

///|
test "DerivedMap: structural rebuild sweeps stale entries" {
  // Verify that `derived_map.clear_cache()` is invoked on rebuild so wrapper
  // Derived cells for old InternIds do not accumulate across structural edits.
  let rt = @incr.Runtime()
  let scope = @incr.Scope::new(rt)
  // First module: defs = [a, b]
  let module_term1 = TypedTerm::Module(
    [("a", TypedTerm::Int(1)), ("b", TypedTerm::Int(2))],
    TypedTerm::Var("a"),
  )
  let term_input = scope.input(module_term1, label="source_term")
  let term_memo = scope.derived(fn() { term_input.get() }, label="source")
  let (result_memo, index) = build_typecheck_pipeline_with_index(
    rt, scope, term_memo,
  )
  let _r1 = result_memo.read().unwrap()
  // Populate derived_map with two entries.
  let a_id = index.intern_table.intern({ name: "a", })
  let b_id = index.intern_table.intern({ name: "b", })
  inspect(index.derived_map.read_or_abort(a_id).typ, content="Int")
  inspect(index.derived_map.read_or_abort(b_id).typ, content="Int")
  inspect(index.derived_map.cache_len(), content="2")
  // Structural change: defs = [b, c]. `b` keeps its identity (same
  // `InternId`); `a` disappears and `c` is new. The wrapper Derived cells
  // keyed on `a_id` and `b_id` are all torn down by
  // `derived_map.clear_cache()` on rebuild — we re-populate only on the next
  // query.
  let module_term2 = TypedTerm::Module(
    [("b", TypedTerm::Int(20)), ("c", TypedTerm::Int(30))],
    TypedTerm::Var("b"),
  )
  term_input.set(module_term2)
  let _r2 = result_memo.read().unwrap()
  // After rebuild, derived_map has been cleared; no stale entries remain.
  inspect(index.derived_map.cache_len(), content="0")
  // `b`'s InternId is stable across the rebuild. `a` is gone (→ error
  // sentinel), `c` is new.
  let b_id2 = index.intern_table.intern({ name: "b", })
  let c_id2 = index.intern_table.intern({ name: "c", })
  inspect(b_id == b_id2, content="true")
  inspect(index.derived_map.read_or_abort(b_id2).typ, content="Int")
  inspect(index.derived_map.read_or_abort(c_id2).typ, content="Int")
  inspect(index.derived_map.read_or_abort(a_id).had_error, content="true")
  inspect(index.derived_map.cache_len(), content="3")
  scope.dispose()
}

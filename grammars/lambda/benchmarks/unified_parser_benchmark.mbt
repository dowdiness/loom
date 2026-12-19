// ReactiveParser benchmarks: signal/derived publish overhead on top of
// the incremental engine, replace_source, and apply_changes reuse path.
// Run with: moon bench --release

///|
fn unified_parser_benchmark_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-benchmarks-unified-parser")
}

///|
test "parser: cold - new + derive_ast" (b : @bench.T) {
  b.bench(fn() {
    let parser = @reactive.ReactiveParser(
      "(f, x) => if f x then x + 1 else x - 1",
      @lambda.lambda_language,
      source_id=unified_parser_benchmark_source_id(),
    )
    let ast = parser.derive_ast(@lambda.lambda_fold_node)
    b.keep(ast.read_or_abort())
  })
}

///|
test "parser: warm - ast read with no source change" (b : @bench.T) {
  let parser = @reactive.ReactiveParser(
    "(f, x) => if f x then x + 1 else x - 1",
    @lambda.lambda_language,
    source_id=unified_parser_benchmark_source_id(),
  )
  let ast = parser.derive_ast(@lambda.lambda_fold_node)
  let _ = ast.read_or_abort()
  b.bench(fn() { b.keep(ast.read_or_abort()) })
}

///|
test "parser: full recompute - replace_source + ast" (b : @bench.T) {
  let parser = @reactive.ReactiveParser(
    "(f, x) => if f x then x + 1 else x - 1",
    @lambda.lambda_language,
    source_id=unified_parser_benchmark_source_id(),
  )
  let ast = parser.derive_ast(@lambda.lambda_fold_node)
  let _ = ast.read_or_abort()
  b.bench(fn() {
    let _ = parser.replace_source("(f, x) => if f x then x + 2 else x - 1")
    let result = ast.read_or_abort()
    let _ = parser.replace_source("(f, x) => if f x then x + 1 else x - 1")
    let _ = ast.read_or_abort()
    b.keep(result)
  })
}

///|
test "parser: apply_changes - single char flip in nested lambda" (b : @bench.T) {
  let s1 = "(f, x) => if f x then x + 1 else x - 1"
  let parser = @reactive.ReactiveParser(
    s1,
    @lambda.lambda_language,
    source_id=unified_parser_benchmark_source_id(),
  )
  let ast = parser.derive_ast(@lambda.lambda_fold_node)
  let _ = ast.read_or_abort()
  let target = match s1.find("x + 1") {
    Some(i) => i + 4
    None => abort("test setup: '+ 1' not found in source")
  }
  let fwd = bench_replace(s1.length(), target, 1, "2")
  let bwd = bench_replace(s1.length(), target, 1, "1")
  b.bench(fn() {
    let _ = try! parser.apply_changes(fwd)
    let _ = ast.read_or_abort()
    let _ = try! parser.apply_changes(bwd)
    b.keep(ast.read_or_abort())
  })
}

///|
test "parity: Parser apply_changes - let init edit" (b : @bench.T) {
  b.bench(fn() {
    let parser = @loom.Parser(
      "let x = 1\ny",
      @lambda.lambda_language,
      source_id=unified_parser_benchmark_source_id(),
    )
    b.keep(try! parser.apply_changes(bench_replace(11, 8, 1, "2")))
  })
}

///|
test "parity: ReactiveParser apply_changes - let init edit" (b : @bench.T) {
  b.bench(fn() {
    let parser = @reactive.ReactiveParser(
      "let x = 1\ny",
      @lambda.lambda_language,
      source_id=unified_parser_benchmark_source_id(),
    )
    let ast = parser.derive_ast(@lambda.lambda_fold_node)
    let _ = ast.read_or_abort()
    let _ = try! parser.apply_changes(bench_replace(11, 8, 1, "2"))
    b.keep(ast.read_or_abort())
  })
}

///|
test "parser: diagnostics - valid <-> malformed cycle" (b : @bench.T) {
  let parser = @reactive.ReactiveParser(
    "(x) => x",
    @lambda.lambda_language,
    source_id=unified_parser_benchmark_source_id(),
  )
  let _ = parser.diagnostics().read_or_abort()
  b.bench(fn() {
    let _ = parser.replace_source("(x) =>")
    b.keep(parser.diagnostics().read_or_abort())
    let _ = parser.replace_source("(x) => x")
    let _ = parser.diagnostics().read_or_abort()
  })
}

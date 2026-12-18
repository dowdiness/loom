// Benchmarks for incremental parser performance
// Run with: moon bench --package dowdiness/lambda/benchmarks --release

///|
fn benchmark_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-benchmarks-core")
}

///|
fn bench_replace(
  source_length : Int32,
  start : Int32,
  delete_len : Int32,
  inserted : String,
) -> @text_change.ChangeSet {
  try! @text_change.ChangeSet(source_length~, changes=[
    @text_change.TextChange::ReplaceRange(start~, delete_len~, inserted~),
  ])
}

///|
/// Benchmark: Full parse of simple expression
test "full parse - simple" (b : @bench.T) {
  b.bench(fn() {
    let result = @lambda.parse(benchmark_source_id(), "42") catch {
      _ => abort("benchmark failed")
    }
    b.keep(result)
  })
}

///|
/// Benchmark: Full parse of lambda expression
test "full parse - lambda" (b : @bench.T) {
  b.bench(fn() {
    let result = @lambda.parse(benchmark_source_id(), "(x) => x") catch {
      _ => abort("benchmark failed")
    }
    b.keep(result)
  })
}

///|
/// Benchmark: Full parse of nested lambdas
test "full parse - nested lambdas" (b : @bench.T) {
  b.bench(fn() {
    let result = @lambda.parse(benchmark_source_id(), "(f, x) => f (f x)") catch {
      _ => abort("benchmark failed")
    }
    b.keep(result)
  })
}

///|
/// Benchmark: Full parse of arithmetic expression
test "full parse - arithmetic" (b : @bench.T) {
  b.bench(fn() {
    let result = @lambda.parse(benchmark_source_id(), "1 + 2 - 3 + 4") catch {
      _ => abort("benchmark failed")
    }
    b.keep(result)
  })
}

///|
/// Benchmark: Full parse of complex expression
test "full parse - complex" (b : @bench.T) {
  b.bench(fn() {
    let result = @lambda.parse(
      benchmark_source_id(),
      "(f, x) => if f x then x + 1 else x - 1",
    ) catch {
      _ => abort("benchmark failed")
    }
    b.keep(result)
  })
}

///|
/// Benchmark: Tokenization
test "tokenization" (b : @bench.T) {
  b.bench(fn() {
    let result = try! @lexer.tokenize("(f, x) => f x")
    b.keep(result)
  })
}

///|
/// Benchmark: Incremental parser - initial parse
test "incremental - initial parse" (b : @bench.T) {
  b.bench(fn() {
    let parser = @loom.Parser(
      "x",
      @lambda.lambda_language,
      source_id=benchmark_source_id(),
    )
    b.keep(parser.snapshot())
  })
}

///|
/// Benchmark: Incremental parser - small edit
test "incremental - small edit" (b : @bench.T) {
  b.bench(fn() {
    let parser = @loom.Parser(
      "x",
      @lambda.lambda_language,
      source_id=benchmark_source_id(),
    )
    let result = try! parser.apply_changes(bench_replace(1, 1, 0, " + 1"))
    b.keep(result)
  })
}

///|
/// Benchmark: Incremental parser - multiple edits
test "incremental - multiple edits" (b : @bench.T) {
  b.bench(fn() {
    let parser = @loom.Parser(
      "x",
      @lambda.lambda_language,
      source_id=benchmark_source_id(),
    )
    let _ = try! parser.apply_changes(bench_replace(1, 1, 0, " + 1"))
    let result = try! parser.apply_changes(bench_replace(5, 4, 1, "2"))
    b.keep(result)
  })
}

///|
/// Benchmark: Incremental parser - replacement edit
test "incremental - replacement" (b : @bench.T) {
  b.bench(fn() {
    let parser = @loom.Parser(
      "(x) => x",
      @lambda.lambda_language,
      source_id=benchmark_source_id(),
    )
    let result = try! parser.apply_changes(bench_replace(8, 1, 1, "y"))
    b.keep(result)
  })
}

///|
/// Benchmark: Error recovery - valid input
test "error recovery - valid" (b : @bench.T) {
  b.bench(fn() {
    let result = @lambda.parse(benchmark_source_id(), "(x) => x") catch {
      _ => abort("benchmark failed")
    }
    b.keep(result)
  })
}

///|
/// Benchmark: Error recovery - error input
test "error recovery - error" (b : @bench.T) {
  b.bench(fn() {
    let (term, _) = @lambda.parse_term(benchmark_source_id(), "(,) => x")
    b.keep(term)
  })
}

///|
/// Benchmark: Full parse of let definition + expression.
test "full parse - let" (b : @bench.T) {
  b.bench(fn() {
    let (term, _) = @lambda.parse_term(benchmark_source_id(), "let x = 1\nx")
    b.keep(term)
  })
}

///|
/// Benchmark: Full parse of nested let definitions.
test "full parse - nested let" (b : @bench.T) {
  b.bench(fn() {
    let (term, _) = @lambda.parse_term(
      benchmark_source_id(),
      "let x = 1\nlet y = x + 1\ny",
    )
    b.keep(term)
  })
}

///|
/// Benchmark: Incremental parser - let body edit.
test "incremental - let body edit" (b : @bench.T) {
  b.bench(fn() {
    let parser = @loom.Parser(
      "let x = 1\ny",
      @lambda.lambda_language,
      source_id=benchmark_source_id(),
    )
    let result = try! parser.apply_changes(bench_replace(11, 10, 1, "z"))
    b.keep(result)
  })
}

///|
/// Benchmark: Incremental parser - let init edit.
test "incremental - let init edit" (b : @bench.T) {
  b.bench(fn() {
    let parser = @loom.Parser(
      "let x = 1\ny",
      @lambda.lambda_language,
      source_id=benchmark_source_id(),
    )
    let result = try! parser.apply_changes(bench_replace(11, 8, 1, "2"))
    b.keep(result)
  })
}

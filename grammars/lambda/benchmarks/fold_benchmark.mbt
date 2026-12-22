// fold_benchmark.mbt — CstFold cache hit rate and wall-time benchmarks.

///|
fn fold_benchmark_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-benchmarks-fold")
}

///|
fn tail_literal_offset(source : String) -> Int32 {
  let mut i = source.length() - 1
  while i >= 0 && source.code_unit_at(i) != '\n' {
    i = i - 1
  }
  i = i - 1
  while i >= 0 && source.code_unit_at(i) != '=' {
    i = i - 1
  }
  i + 2
}

///|
test "CstFold stats: 80-let incremental edit reuses most subtrees" {
  let source = make_let_chain(80, "0")
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=fold_benchmark_source_id(),
  )
  let fold = @loom.CstFold(@lambda.lambda_fold_node)
  let _ = fold.fold(parser.snapshot().syntax.cst_node())
  let edit_start = tail_literal_offset(source)
  let snap2 = try! parser.apply_changes(
    bench_replace(source.length(), edit_start, 1, "1"),
  )
  let _ = fold.fold(snap2.syntax.cst_node())
  let stats = fold.stats()
  inspect(stats.reused > stats.recomputed, content="true")
}

///|
test "fold benchmark: 80 lets - initial parse+fold" (b : @bench.T) {
  let source = make_let_chain(80, "0")
  b.bench(fn() {
    let parser = @loom.Parser(
      source,
      @lambda.lambda_language,
      source_id=fold_benchmark_source_id(),
    )
    let fold = @loom.CstFold(@lambda.lambda_fold_node)
    b.keep(fold.fold(parser.snapshot().syntax.cst_node()))
  })
}

///|
test "fold benchmark: 80 lets - incremental fold after single edit" (
  b : @bench.T,
) {
  let source = make_let_chain(80, "0")
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=fold_benchmark_source_id(),
  )
  let fold = @loom.CstFold(@lambda.lambda_fold_node)
  let _ = fold.fold(parser.snapshot().syntax.cst_node())
  let edit_start = tail_literal_offset(source)
  let fwd = bench_replace(source.length(), edit_start, 1, "1")
  let bwd = bench_replace(source.length(), edit_start, 1, "0")
  b.bench(fn() {
    let s1 = try! parser.apply_changes(fwd)
    let _ = fold.fold(s1.syntax.cst_node())
    let s2 = try! parser.apply_changes(bwd)
    b.keep(fold.fold(s2.syntax.cst_node()))
  })
}

///|
test "fold benchmark: 320 lets - initial parse+fold" (b : @bench.T) {
  let source = make_let_chain(320, "0")
  b.bench(fn() {
    let parser = @loom.Parser(
      source,
      @lambda.lambda_language,
      source_id=fold_benchmark_source_id(),
    )
    let fold = @loom.CstFold(@lambda.lambda_fold_node)
    b.keep(fold.fold(parser.snapshot().syntax.cst_node()))
  })
}

///|
test "fold benchmark: 320 lets - incremental fold after single edit" (
  b : @bench.T,
) {
  let source = make_let_chain(320, "0")
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=fold_benchmark_source_id(),
  )
  let fold = @loom.CstFold(@lambda.lambda_fold_node)
  let _ = fold.fold(parser.snapshot().syntax.cst_node())
  let edit_start = tail_literal_offset(source)
  let fwd = bench_replace(source.length(), edit_start, 1, "1")
  let bwd = bench_replace(source.length(), edit_start, 1, "0")
  b.bench(fn() {
    let s1 = try! parser.apply_changes(fwd)
    let _ = fold.fold(s1.syntax.cst_node())
    let s2 = try! parser.apply_changes(bwd)
    b.keep(fold.fold(s2.syntax.cst_node()))
  })
}

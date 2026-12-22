// Let-chain benchmarks: matches the CRDT editor's actual workload.
// The editor generates "let x0 = 0\nlet x1 = 0\n...\nlet xN = T\nxN".

///|
fn let_chain_benchmark_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-benchmarks-let-chain")
}

///|
fn make_let_chain(n : Int32, tail_literal : String) -> String {
  let segments : Array[String] = []
  for i = 0; i < n - 1; i = i + 1 {
    segments.push("let x\{i} = 0\n")
  }
  segments.push("let x\{n - 1} = \{tail_literal}\nx\{n - 1}")
  segments.join("")
}

///|
test "let-chain: 80 lets - initial parse" (b : @bench.T) {
  let source = make_let_chain(80, "0")
  b.bench(fn() {
    let parser = @loom.Parser(
      source,
      @lambda.lambda_language,
      source_id=let_chain_benchmark_source_id(),
    )
    b.keep(parser.snapshot())
  })
}

///|
test "let-chain: 320 lets - initial parse" (b : @bench.T) {
  let source = make_let_chain(320, "0")
  b.bench(fn() {
    let parser = @loom.Parser(
      source,
      @lambda.lambda_language,
      source_id=let_chain_benchmark_source_id(),
    )
    b.keep(parser.snapshot())
  })
}

///|
test "let-chain: 80 lets - edit-only at tail" (b : @bench.T) {
  let source = make_let_chain(80, "0")
  let edit_pos = source.length() - "0\nx79".length()
  let fwd = bench_replace(source.length(), edit_pos, 1, "1")
  let bwd = bench_replace(source.length(), edit_pos, 1, "0")
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=let_chain_benchmark_source_id(),
  )
  b.bench(fn() {
    let _ = try! parser.apply_changes(fwd)
    let snap = try! parser.apply_changes(bwd)
    b.keep(snap)
  })
}

///|
test "let-chain: 320 lets - edit-only at tail" (b : @bench.T) {
  let source = make_let_chain(320, "0")
  let edit_pos = source.length() - "0\nx319".length()
  let fwd = bench_replace(source.length(), edit_pos, 1, "1")
  let bwd = bench_replace(source.length(), edit_pos, 1, "0")
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=let_chain_benchmark_source_id(),
  )
  b.bench(fn() {
    let _ = try! parser.apply_changes(fwd)
    let snap = try! parser.apply_changes(bwd)
    b.keep(snap)
  })
}

///|
test "let-chain: 80 lets - full reparse" (b : @bench.T) {
  let edited = make_let_chain(80, "1")
  b.bench(fn() {
    let (tree, _) = @lambda.parse_cst(let_chain_benchmark_source_id(), edited)
    b.keep(tree)
  })
}

///|
test "let-chain: 320 lets - full reparse" (b : @bench.T) {
  let edited = make_let_chain(320, "1")
  b.bench(fn() {
    let (tree, _) = @lambda.parse_cst(let_chain_benchmark_source_id(), edited)
    b.keep(tree)
  })
}

///|
test "let-chain: 80 lets - reuse count for tail edit" {
  let source = make_let_chain(80, "0")
  let edit_pos = source.length() - "0\nx79".length()
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=let_chain_benchmark_source_id(),
  )
  let snap = try! parser.apply_changes(
    bench_replace(source.length(), edit_pos, 1, "1"),
  )
  inspect(snap.reuse_count > 0, content="true")
}

///|
test "let-chain: 320 lets - reuse count for tail edit" {
  let source = make_let_chain(320, "0")
  let edit_pos = source.length() - "0\nx319".length()
  let parser = @loom.Parser(
    source,
    @lambda.lambda_language,
    source_id=let_chain_benchmark_source_id(),
  )
  let snap = try! parser.apply_changes(
    bench_replace(source.length(), edit_pos, 1, "1"),
  )
  inspect(snap.reuse_count > 0, content="true")
}

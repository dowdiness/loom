// Microbenchmarks for zero-copy lexing investigation (issue #61).
// Run with: moon bench --release -p dowdiness/lambda/benchmarks -f zero_copy_benchmark.mbt

///|
fn zero_copy_benchmark_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-benchmarks-zero-copy")
}

///|
fn make_token_source() -> String {
  let mut s = "1"
  for i = 2; i <= 55; i = i + 1 {
    s = s + " + " + i.to_string()
  }
  s
}

///|
fn make_short_id_source() -> String {
  for i in 1..<55; s = "a" {
    continue s + " + " + (97 + i % 26).unsafe_to_char().to_string()
  } nobreak {
    s
  }
}

///|
fn make_long_id_source() -> String {
  for i in 1..<55; s = "abcdefghijklmnopqrst" {
    for j in 0..<20; id = "" {
      continue id + (97 + (i + j) % 26).to_string()
    } nobreak {
      continue s + " + " + id
    }
  } nobreak {
    s
  }
}

///|
test "zero-copy: tokenize - integers (baseline)" (b : @bench.T) {
  let source = make_token_source()
  b.bench(fn() { b.keep(try! @lexer.tokenize(source)) })
}

///|
test "zero-copy: tokenize - short identifiers" (b : @bench.T) {
  let source = make_short_id_source()
  b.bench(fn() { b.keep(try! @lexer.tokenize(source)) })
}

///|
test "zero-copy: tokenize - long identifiers" (b : @bench.T) {
  let source = make_long_id_source()
  b.bench(fn() { b.keep(try! @lexer.tokenize(source)) })
}

///|
test "zero-copy: full parse - integers (baseline)" (b : @bench.T) {
  let source = make_token_source()
  b.bench(fn() {
    let (tree, _) = @lambda.parse_cst(zero_copy_benchmark_source_id(), source)
    b.keep(tree)
  })
}

///|
test "zero-copy: full parse - short identifiers" (b : @bench.T) {
  let source = make_short_id_source()
  b.bench(fn() {
    let (tree, _) = @lambda.parse_cst(zero_copy_benchmark_source_id(), source)
    b.keep(tree)
  })
}

///|
test "zero-copy: full parse - long identifiers" (b : @bench.T) {
  let source = make_long_id_source()
  b.bench(fn() {
    let (tree, _) = @lambda.parse_cst(zero_copy_benchmark_source_id(), source)
    b.keep(tree)
  })
}

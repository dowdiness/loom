// Reproducible benchmark for deep nested block-quote prefix tokenization.

///|
fn bench_line_end_cache_nested_quotes(b : @bench.T, depth : Int32) -> Unit {
  let source = line_end_cache_nested_quote_doc(depth, 100)
  b.bench(() => b.keep(@lexer.tokenize(source)))
}

///|
test "line-end cache: depth 1 cached" (b : @bench.T) {
  bench_line_end_cache_nested_quotes(b, 1)
}

///|
test "line-end cache: depth 8 cached" (b : @bench.T) {
  bench_line_end_cache_nested_quotes(b, 8)
}

///|
test "line-end cache: depth 32 cached" (b : @bench.T) {
  bench_line_end_cache_nested_quotes(b, 32)
}

///|
test "line-end cache: depth 128 cached" (b : @bench.T) {
  bench_line_end_cache_nested_quotes(b, 128)
}

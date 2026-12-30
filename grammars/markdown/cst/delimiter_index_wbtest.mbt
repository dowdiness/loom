// Adversarial delimiter-index benchmarks.
//
// Each fixture prebuilds R distinct unmatched backtick-run lengths. The timed
// body measures only successor-index traversal, excluding lexing and parser
// context construction.

///|
fn benchmark_delimiter_index(b : @bench.T, run_count : Int32) -> Unit {
  let tokens : Array[InlineAnalysisToken] = []
  let mut start = 0
  for length in 1..<=run_count {
    tokens.push({
      kind: AnalysisBacktick,
      text: "",
      start,
      end: start + length,
      first: Some('`'),
      last: Some('`'),
      ends_with_odd_backslashes: false,
    })
    // A gap keeps the runs apart.
    start += length + 1
  }
  b.bench(() => b.keep(build_code_span_delimiter_index(tokens)))
}

///|
test "bench: code-span delimiter index R=512" (b : @bench.T) {
  benchmark_delimiter_index(b, 512)
}

///|
test "bench: code-span delimiter index R=1024" (b : @bench.T) {
  benchmark_delimiter_index(b, 1024)
}

///|
test "bench: code-span delimiter index R=2048" (b : @bench.T) {
  benchmark_delimiter_index(b, 2048)
}

// Same-line list marker guard benchmark.
//
// Measures the prefix-heavy case with 1024 `- ` markers on one line.

///|
fn same_line_list_facts_benchmark_input(marker_count : Int32) -> String {
  "- ".repeat(marker_count) + "text\n"
}

///|
fn same_line_list_facts_workload(source : String) -> Int32 {
  let result = @lexer.make_markdown_lexer().lex(
    @diagnostic.SourceId("same-line-list-facts"),
    source,
  )
  result.tokens().length()
}

///|
test "same-line list facts: 1024 markers" (b : @bench.T) {
  let source = same_line_list_facts_benchmark_input(1024)
  b.bench(() => b.keep(same_line_list_facts_workload(source)))
}

///|
test "same-line list facts: 1024 markers stateless control" (b : @bench.T) {
  let source = same_line_list_facts_benchmark_input(1024)
  b.bench(() => b.keep(same_line_list_facts_workload(source)))
}

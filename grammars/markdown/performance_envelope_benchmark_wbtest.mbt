// Private lexer-buffer probes for #838.

///|
fn bench_perf_buffer_build(b : @bench.T, count : Int32) -> Unit {
  let source_id = @diagnostic.SourceId("markdown-perf-buffer")
  let source = perf_work_paragraph_doc(count)
  let lexer = @lexer.make_markdown_lexer()
  b.bench(fn() {
    let res = lexer.lex(source_id, source)
    b.keep(res.tokens().length())
    b.keep(res.diagnostics())
  })
}

///|
fn bench_perf_pretokenized_cst(b : @bench.T, count : Int32) -> Unit {
  let source_id = @diagnostic.SourceId("markdown-perf-pretokenized-cst")
  let source = perf_work_paragraph_doc(count)
  b.bench(fn() {
    let snap = markdown_language.parse_once(source_id, source)
    b.keep(snap.syntax)
    b.keep(snap.diagnostics)
  })
}

///|
fn bench_perf_buffer_rebuild_cycle(b : @bench.T, count : Int32) -> Unit {
  let source_id = @diagnostic.SourceId("markdown-perf-rebuild")
  let source = perf_work_paragraph_doc(count)
  let (edited, _) = perf_work_middle_edit(source)
  let lexer = @lexer.make_markdown_lexer()
  b.bench(fn() {
    b.keep(lexer.lex(source_id, edited).tokens().length())
    b.keep(lexer.lex(source_id, source).tokens().length())
  })
}

///|
fn bench_perf_buffer_update_cycle(b : @bench.T, count : Int32) -> Unit {
  let source_id = @diagnostic.SourceId("markdown-perf-update")
  let source = perf_work_paragraph_doc(count)
  let (edited, edit) = perf_work_middle_edit(source)
  let parser = @loom.Parser(source_id, source, markdown_language)
  b.bench(fn() {
    b.keep(apply_imperative_test_edit(parser, edit, edited).syntax)
    b.keep(apply_imperative_test_edit(parser, edit, source).syntax)
  })
}

///|
test "perf envelope: token buffer build 10 paragraphs" (b : @bench.T) {
  bench_perf_buffer_build(b, 10)
}

///|
test "perf envelope: token buffer build 100 paragraphs" (b : @bench.T) {
  bench_perf_buffer_build(b, 100)
}

///|
test "perf envelope: token buffer build 500 paragraphs" (b : @bench.T) {
  bench_perf_buffer_build(b, 500)
}

///|
test "perf envelope: pretokenized CST 10 paragraphs" (b : @bench.T) {
  bench_perf_pretokenized_cst(b, 10)
}

///|
test "perf envelope: pretokenized CST 100 paragraphs" (b : @bench.T) {
  bench_perf_pretokenized_cst(b, 100)
}

///|
test "perf envelope: pretokenized CST 500 paragraphs" (b : @bench.T) {
  bench_perf_pretokenized_cst(b, 500)
}

///|
test "perf envelope: token buffer rebuild cycle 100 paragraphs" (b : @bench.T) {
  bench_perf_buffer_rebuild_cycle(b, 100)
}

///|
test "perf envelope: token buffer rebuild cycle 500 paragraphs" (b : @bench.T) {
  bench_perf_buffer_rebuild_cycle(b, 500)
}

///|
test "perf envelope: token buffer update cycle 100 paragraphs" (b : @bench.T) {
  bench_perf_buffer_update_cycle(b, 100)
}

///|
test "perf envelope: token buffer update cycle 500 paragraphs" (b : @bench.T) {
  bench_perf_buffer_update_cycle(b, 500)
}

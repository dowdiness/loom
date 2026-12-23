///|
using @delimiter {
  type EmphasisDelimiterMarker,
  type DelimiterResolverEvent,
  resolve_delimiter_events,
}

///|
fn parse_cst(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (@seam.CstNode, @loom.DiagnosticSet) {
  @cst.parse(source_id, source)
}

///|
fn delimiter_performance_source_id(
  source_identity : String,
) -> @diagnostic.SourceId {
  @diagnostic.SourceId(source_identity)
}

///|
fn delimiter_performance_new_syntax_parser(
  source_identity : String,
  source : String,
) -> @loom.Parser {
  @loom.Parser(
    source,
    @cst.language,
    source_id=@diagnostic.SourceId(source_identity),
  )
}

///|
fn delimiter_performance_apply_edit(
  parser : @loom.Parser,
  start : Int32,
  old_len : Int32,
  new_len : Int32,
  updated : String,
) -> Unit {
  apply_test_edit(parser, TestEdit(start, old_len, new_len), updated)
}

///|
fn delimiter_performance_assert_matches_fresh(
  source_identity : String,
  label : String,
  parser : @loom.Parser,
  source : String,
) -> Unit raise {
  let fresh = delimiter_performance_new_syntax_parser(source_identity, source)
  guard parser.snapshot().source == source else {
    fail("unexpected incremental source: " + label)
  }
  guard parser.snapshot().syntax == fresh.snapshot().syntax else {
    fail("incremental syntax differs from a fresh parse: " + label)
  }
  guard parser.snapshot().diagnostics.format() ==
    fresh.snapshot().diagnostics.format() else {
    fail("incremental diagnostics differ from a fresh parse: " + label)
  }
}

///|
fn delimiter_performance_full_parse_runner(
  source_identity : String,
  source : String,
) -> () -> @seam.CstNode {
  let source_id = @diagnostic.SourceId(source_identity)
  () => {
    let (cst, _) = @cst.parse(source_id, source)
    cst
  }
}

///|
fn experimental_markdown_ir_to_commonmark_html(ir : @ir.Node) -> String {
  @ir.to_html(ir)
}

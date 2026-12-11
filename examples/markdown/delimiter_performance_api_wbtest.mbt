///|
fn delimiter_performance_new_syntax_parser(
  source_identity : String,
  source : String,
) -> @reactive.ReactiveParser {
  try! @reactive.ReactiveParser(
    @diagnostic.SourceId(source_identity),
    source,
    markdown_language,
  )
}

///|
fn delimiter_performance_full_parse_runner(
  source_identity : String,
  source : String,
) -> () -> @seam.CstNode {
  let source_id = @diagnostic.SourceId(source_identity)
  () => {
    let (cst, _) = parse_cst(source_id, source) catch {
      _ => abort("parse failed")
    }
    cst
  }
}

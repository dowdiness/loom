///|
fn markdown_document_benchmark_parse_runner(source : String) -> () -> String {
  let source_id = @diagnostic.SourceId("markdown-document-benchmark-source")
  () => {
    let document = parse(source, source_id~)
    document.source()
  }
}

///|
fn markdown_document_benchmark_semantic_read_runner(
  source : String,
) -> () -> @ir.Node {
  let source_id = @diagnostic.SourceId("markdown-document-benchmark-read")
  let document = parse(source, source_id~)
  () => document.ir()
}

///|
fn markdown_document_benchmark_block_runner(
  source : String,
) -> () -> @ast.Block {
  let source_id = @diagnostic.SourceId("markdown-document-benchmark-block")
  let document = parse(source, source_id~)
  () => document.to_block()
}

///|
fn markdown_document_benchmark_mdast_runner(source : String) -> () -> Json {
  let source_id = @diagnostic.SourceId("markdown-document-benchmark-mdast")
  let document = parse(source, source_id~)
  () => document.to_mdast_json()
}

///|
fn markdown_document_benchmark_preserve_runner(source : String) -> () -> String {
  let source_id = @diagnostic.SourceId("markdown-document-benchmark-preserve")
  let document = parse(source, source_id~)
  () => document.preserve_rewrite()
}

///|
fn markdown_document_benchmark_local_rewrite_runner(
  source : String,
) -> () -> String {
  let source_id = @diagnostic.SourceId("markdown-document-benchmark-local")
  let document = parse(source, source_id~)
  let selection = match document.root().children() {
    [_heading, paragraph, ..] =>
      match paragraph.children() {
        [link] =>
          match document.selection(link, kind=SelectionKind::Destination) {
            Some(selection) => selection
            None => abort("source-bound local-rewrite target missing")
          }
        _ => abort("source-bound local-rewrite link missing")
      }
    _ => abort("source-bound local-rewrite paragraph missing")
  }
  () => selection.rewrite(replacement_text="https://changed.test")
}

///|
fn markdown_document_benchmark_ir_only_runner(source : String) -> () -> String {
  let source_id = @diagnostic.SourceId("markdown-document-benchmark-ir-only")
  let document = parse(source, source_id~)
  () => @ir.to_commonmark_html(document.ir())
}

///|
fn markdown_document_benchmark_attachment_runner(
  source : String,
) -> () -> String {
  let source_id = @diagnostic.SourceId("markdown-document-benchmark-attachment")
  let parser = @reactive.ReactiveParser(source_id, source, @cst.language)
  let attachment = SemanticAttachment::SemanticAttachment(parser)
  () => attachment.source_document().source()
}

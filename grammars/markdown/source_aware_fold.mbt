///|
/// Source-aware Block lowering used when the top-level caller already owns the
/// current document string. This keeps indented-code column handling explicit
/// and avoids rebuilding the syntax root for each code block.
///
/// This walk reads absolute token columns from source, so it deliberately
/// avoids `CstFold`'s position-independent green-tree cache.
fn fold_markdown_syntax_with_source(
  syntax : @seam.SyntaxNode,
  source : String,
) -> Block {
  fn lower_green(node : @seam.CstNode) -> Block {
    markdown_fold_node(node, lower_green)
  }
  fn lower(node : @seam.SyntaxNode) -> Block {
    let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(node.kind())
    match kind {
      @syntax.DocumentNode => {
        let blocks : Array[Block] = []
        for child in node.children() {
          let child_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
            child.kind(),
          )
          match child_kind {
            @syntax.HeadingNode
            | @syntax.ParagraphNode
            | @syntax.BlockQuoteNode
            | @syntax.UnorderedListNode
            | @syntax.OrderedListNode
            | @syntax.CodeBlockNode
            | @syntax.HtmlBlockNode
            | @syntax.ThematicBreakNode
            | @syntax.ErrorNode => blocks.push(lower(child))
            _ => ()
          }
        }
        Block::Document(ReadOnlyArray::from_array(blocks))
      }
      @syntax.CodeBlockNode =>
        Block::CodeBlock(
          code_block_info_string(node.cst_node()),
          code_block_value_with_source(node, source),
        )
      _ => lower_green(node.cst_node())
    }
  }
  lower(syntax)
}

///|
/// Pure branch selection for the list item's indented-flow shell. The parser
/// supplies only token facts and the already-computed indentation; execution
/// remains owned by cst_parser.mbt.
priv enum ListItemFlowDecision {
  Stop
  IndentedCode
  NestedList
  PrefixedBlock
  PrefixedParagraph
}

///|
fn decide_list_item_indented_flow(
  current : @token.Token,
  next : @token.Token,
  indent : Int32?,
  context : ListItemFlowContext,
  code_indent : Int32,
  prefixed_block_start : Bool,
) -> ListItemFlowDecision {
  match (current, indent) {
    (Indentation(_), Some(indent)) if indent >= code_indent => IndentedCode
    (Indentation(_), Some(indent)) if indent >= context.content_indent =>
      if prefixed_block_start {
        PrefixedBlock
      } else {
        match next {
          ListMarker | OrderedListMarker(_) => NestedList
          ThematicBreak
          | HeadingMarker(_)
          | CodeFenceOpen(_, _)
          | HtmlBlockOpen(_) => PrefixedBlock
          _ => PrefixedParagraph
        }
      }
    _ => Stop
  }
}

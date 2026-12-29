///|
test "native regression: CommonMark 254 list-relative quote makes progress" {
  // Minimal form of CommonMark 0.31.2 example 254 that previously repeated an
  // empty BlockQuoteNode until native EventBuffer growth aborted the process.
  let source_id = @diagnostic.SourceId(
    "markdown-native-regression-commonmark-254-minimal",
  )
  let source = "1.  \n    > y\n"
  let (cst, diagnostics) = @cst.parse(source_id, source)
  let syntax = @seam.SyntaxNode(cst)
  inspect(syntax.text(), content=source)
  inspect(diagnostics.is_empty(), content="true")
  match syntax.children().to_array() {
    [list] => {
      let list_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
        list.kind(),
      )
      inspect(list_kind, content="OrderedListNode")
      match list.children().to_array() {
        [item] => {
          let item_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
            item.kind(),
          )
          inspect(item_kind, content="ListItemNode")
          match item.children().to_array() {
            [quote] => {
              let quote_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
                quote.kind(),
              )
              inspect(quote_kind, content="BlockQuoteNode")
              inspect(
                quote.text(),
                content=(
                  #|    > y
                ),
              )
            }
            _ => inspect(item.children().count(), content="one block quote")
          }
        }
        _ => inspect(list.children().count(), content="one list item")
      }
    }
    _ => inspect(syntax.children().count(), content="one ordered list")
  }
}

///|
test "native regression: CommonMark 254 full input completes" {
  let source_id = @diagnostic.SourceId(
    "markdown-native-regression-commonmark-254-full",
  )
  let source = "1.  A paragraph\n" +
    "    with two lines.\n" +
    "\n" +
    "        indented code\n" +
    "\n" +
    "    > A block quote.\n"
  let (cst, diagnostics) = @cst.parse(source_id, source)
  inspect(@seam.SyntaxNode(cst).text(), content=source)
  inspect(diagnostics.is_empty(), content="true")
}

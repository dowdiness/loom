///|
test "literal fallback: unclosed bold delimiter" {
  inspect(
    @markdown.parse_block_ast(
      @diagnostic.SourceId("markdown-error-recovery-unclosed-bold"),
      "**unclosed\n",
    ),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [Text("**unclosed")]>)]>)
    ),
  )
}

///|
test "literal fallback: unclosed link opener" {
  inspect(
    @markdown.parse_block_ast(
      @diagnostic.SourceId("markdown-error-recovery-unclosed-link"),
      "[unclosed\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Text("["), Text("unclosed")]>)]>,
      #|)
    ),
  )
}

///|
test "error recovery: unclosed code fence" {
  inspect(
    @markdown.parse_block_ast(
      @diagnostic.SourceId("markdown-error-recovery-unclosed-fence"),
      "```\ncode without close\n",
    ),
    content=(
      #|Document(<ReadOnlyArray: [CodeBlock("", "code without close")]>)
    ),
  )
}

///|
test "error recovery: unmatched code-span run stays literal" {
  inspect(
    @markdown.parse_block_ast(
      @diagnostic.SourceId("markdown-error-recovery-unmatched-code-span"),
      "``unclosed *em*\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      Paragraph(
      #|        <ReadOnlyArray:
      #|          [Text("``"), Text("unclosed "), Italic(<ReadOnlyArray: [Text("em")]>)]>,
      #|      ),
      #|    ]>,
      #|)
    ),
  )
}

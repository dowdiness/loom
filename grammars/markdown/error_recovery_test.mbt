///|
test "literal fallback: unclosed bold delimiter" {
  inspect(
    @markdown.parse(
      "**unclosed\n",
      source_id=@diagnostic.SourceId("markdown-error-recovery-unclosed-bold"),
    ).to_block(),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [Text("**unclosed")]>)]>)
    ),
  )
}

///|
test "literal fallback: unclosed link opener" {
  inspect(
    @markdown.parse(
      "[unclosed\n",
      source_id=@diagnostic.SourceId("markdown-error-recovery-unclosed-link"),
    ).to_block(),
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
    @markdown.parse(
      "```\ncode without close\n",
      source_id=@diagnostic.SourceId("markdown-error-recovery-unclosed-fence"),
    ).to_block(),
    content=(
      #|Document(<ReadOnlyArray: [CodeBlock("", "code without close")]>)
    ),
  )
}

///|
test "error recovery: unmatched code-span run stays literal" {
  inspect(
    @markdown.parse(
      "``unclosed *em*\n",
      source_id=@diagnostic.SourceId(
        "markdown-error-recovery-unmatched-code-span",
      ),
    ).to_block(),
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

///|
test "literal fallback: unclosed bold delimiter" {
  inspect(
    @markdown.parse(
      "**unclosed\n",
      source_id=@diagnostic.SourceId("markdown-error-recovery-unclosed-bold"),
    ).html(),
    content="<p>**unclosed</p>\n",
  )
}

///|
test "literal fallback: unclosed link opener" {
  inspect(
    @markdown.parse(
      "[unclosed\n",
      source_id=@diagnostic.SourceId("markdown-error-recovery-unclosed-link"),
    ).html(),
    content="<p>[unclosed</p>\n",
  )
}

///|
test "error recovery: unclosed code fence" {
  inspect(
    @markdown.parse(
      "```\ncode without close\n",
      source_id=@diagnostic.SourceId("markdown-error-recovery-unclosed-fence"),
    ).html(),
    content="<pre><code>code without close\n</code></pre>\n",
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
    ).html(),
    content="<p>``unclosed <em>em</em></p>\n",
  )
}

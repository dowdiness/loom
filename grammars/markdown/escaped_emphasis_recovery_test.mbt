///|
fn escaped_emphasis_ir_from_source(
  source_id : @diagnostic.SourceId,
  source : String,
) -> @ir.Node {
  let (cst, diagnostics) = @cst.parse(source_id, source)
  @ir.from_syntax(source_id, @seam.SyntaxNode(cst), diagnostics~)
}

///|
fn escaped_emphasis_ir_html(
  source_id : @diagnostic.SourceId,
  source : String,
) -> String {
  @ir.to_html(escaped_emphasis_ir_from_source(source_id, source))
}

///|
fn escaped_emphasis_origin_source(
  source : String,
  origin : @ir.Origin,
) -> String {
  source[origin.start:origin.end].to_owned()
}

///|
test "escaped emphasis recovery: direct and MarkdownIR lowering parity matrix" {
  let source_id = @diagnostic.SourceId(
    "markdown-escaped-emphasis-parity-matrix",
  )
  let sources = [
    "\\*literal*\n",
    "\\*\\*literal**\n",
    "\\" + "\\" + "*em*\n",
    "\\*😈*\n",
    "prefix [\\*😈*](/)\n",
    "\\* literal *unclosed\n",
    "\\*a \\*b***\n",
    "\\*a \\*b\nc**\n",
    "\\*a [oops tail*\n",
    "\\*a [x**](/) b*\n",
    "[\\*\\*😈**](/)\n",
  ]
  for source in sources {
    assert_eq(
      escaped_emphasis_ir_html(source_id, source),
      @markdown.parse(source, source_id~).html(),
    )
  }
}

///|
test "delimiter lowering: unmatched closer capacity is literal text" {
  let source_id = @diagnostic.SourceId("markdown-unmatched-closer-literal")
  let source = "\\*a b**\n"
  inspect(
    @markdown.parse(source, source_id~).html(),
    content=(
      #|<p>*a b**</p>
      #|
    ),
  )
  inspect(
    escaped_emphasis_ir_html(source_id, source),
    content=(
      #|<p>*a b**</p>
      #|
    ),
  )
}

///|
test "delimiter lowering: list-item literal markers stay coalesced" {
  let source_id = @diagnostic.SourceId("markdown-list-item-literal-markers")
  let source = "- \\*a \\*b**\n"
  inspect(
    @markdown.parse(source, source_id~).html(),
    content=(
      #|<ul>
      #|<li>*a *b**</li>
      #|</ul>
      #|
    ),
  )
  inspect(
    escaped_emphasis_ir_html(source_id, source),
    content=(
      #|<ul>
      #|<li>*a *b**</li>
      #|</ul>
      #|
    ),
  )
}

///|
test "delimiter model: nested emphasis origins retain delimiters and content" {
  let source_id = @diagnostic.SourceId("markdown-nested-emphasis-origins")
  let source = "**outer *inner* tail**\n"
  let ir = escaped_emphasis_ir_from_source(source_id, source)
  match ir.children() {
    [paragraph] =>
      match paragraph.children() {
        [bold] => {
          inspect(
            escaped_emphasis_origin_source(source, bold.origin()),
            content="**outer *inner* tail**",
          )
          match bold.content_origin() {
            Some(origin) =>
              inspect(
                escaped_emphasis_origin_source(source, origin),
                content="outer *inner* tail",
              )
            None => inspect("missing", content="bold content origin")
          }
          match bold.children() {
            [_, italic, _] => {
              inspect(
                escaped_emphasis_origin_source(source, italic.origin()),
                content="*inner*",
              )
              match italic.content_origin() {
                Some(origin) =>
                  inspect(
                    escaped_emphasis_origin_source(source, origin),
                    content="inner",
                  )
                None => inspect("missing", content="italic content origin")
              }
            }
            _ => inspect("unexpected", content="nested italic children")
          }
        }
        _ => inspect("unexpected", content="one bold child")
      }
    _ => inspect("unexpected", content="one paragraph")
  }
}

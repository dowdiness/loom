///|
test "fold simple element" {
  let source_id = @diagnostic.SourceId("jsx-ast-simple-element")
  let result = @jsx.parse_ast(source_id, "<div></div>")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="0")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(tag="div", attrs=[], children=[]),
    ]),
  )
}

///|
test "fold nested elements with text" {
  let source_id = @diagnostic.SourceId("jsx-ast-nested-elements")
  let result = @jsx.parse_ast(source_id, "<div><span>hi</span></div>")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="0")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(tag="div", attrs=[], children=[
        @jsx.JsxNode::Element(tag="span", attrs=[], children=[
          @jsx.JsxNode::Text("hi"),
        ]),
      ]),
    ]),
  )
}

///|
test "fold fragment" {
  let source_id = @diagnostic.SourceId("jsx-ast-fragment")
  let result = @jsx.parse_ast(source_id, "<><p>x</p></>")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="0")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Fragment(children=[
        @jsx.JsxNode::Element(tag="p", attrs=[], children=[
          @jsx.JsxNode::Text("x"),
        ]),
      ]),
    ]),
  )
}

///|
test "fold self-closing element" {
  let source_id = @diagnostic.SourceId("jsx-ast-self-closing-element")
  let result = @jsx.parse_ast(source_id, "<br/>")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="0")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(tag="br", attrs=[], children=[]),
    ]),
  )
}

///|
test "fold string attribute strips quotes" {
  let source_id = @diagnostic.SourceId("jsx-ast-string-attribute")
  let result = @jsx.parse_ast(source_id, "<div class=\"foo\"/>")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="0")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(
        tag="div",
        attrs=[
          @jsx.JsxAttr::JsxAttr(
            name="class",
            value=@jsx.JsxAttrValue::StringLit("foo"),
          ),
        ],
        children=[],
      ),
    ]),
  )
}

///|
test "fold expression attribute" {
  let source_id = @diagnostic.SourceId("jsx-ast-expression-attribute")
  let result = @jsx.parse_ast(source_id, "<div id={x}/>")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="0")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(
        tag="div",
        attrs=[
          @jsx.JsxAttr::JsxAttr(
            name="id",
            value=@jsx.JsxAttrValue::ExprSpan(raw="x"),
          ),
        ],
        children=[],
      ),
    ]),
  )
}

///|
test "fold bare attribute" {
  let source_id = @diagnostic.SourceId("jsx-ast-bare-attribute")
  let result = @jsx.parse_ast(source_id, "<div hidden/>")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="0")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(
        tag="div",
        attrs=[
          @jsx.JsxAttr::JsxAttr(name="hidden", value=@jsx.JsxAttrValue::Bare),
        ],
        children=[],
      ),
    ]),
  )
}

///|
test "fold expression child" {
  let source_id = @diagnostic.SourceId("jsx-ast-expression-child")
  let result = @jsx.parse_ast(source_id, "<p>{a + b}</p>")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="0")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(tag="p", attrs=[], children=[
        @jsx.JsxNode::ExprSpan(raw="a + b"),
      ]),
    ]),
  )
}

///|
test "fold expression containing a string with a brace" {
  let source_id = @diagnostic.SourceId("jsx-ast-expression-string-brace")
  let result = @jsx.parse_ast(source_id, "<p>{f(\"a}b\")}</p>")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="0")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(tag="p", attrs=[], children=[
        @jsx.JsxNode::ExprSpan(raw="f(\"a}b\")"),
      ]),
    ]),
  )
}

///|
test "fold multiple roots from a streaming prefix" {
  let source_id = @diagnostic.SourceId("jsx-ast-streaming-prefix")
  let result = @jsx.parse_ast(source_id, "<div/>text")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="0")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(tag="div", attrs=[], children=[]),
      @jsx.JsxNode::Text("text"),
    ]),
  )
}

///|
test "fold unclosed element identically to closed shape" {
  let source_id = @diagnostic.SourceId("jsx-ast-unclosed-element")
  let result = @jsx.parse_ast(source_id, "<div><span>text")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="2")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(tag="div", attrs=[], children=[
        @jsx.JsxNode::Element(tag="span", attrs=[], children=[
          @jsx.JsxNode::Text("text"),
        ]),
      ]),
    ]),
  )
}

///|
test "fold truncated attribute string keeps scanned content" {
  let source_id = @diagnostic.SourceId("jsx-ast-truncated-attribute-string")
  let result = @jsx.parse_ast(source_id, "<div class=\"fo")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="2")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(
        tag="div",
        attrs=[
          @jsx.JsxAttr::JsxAttr(
            name="class",
            value=@jsx.JsxAttrValue::StringLit("fo"),
          ),
        ],
        children=[],
      ),
    ]),
  )
}

///|
test "fold truncated expression keeps scanned content" {
  let source_id = @diagnostic.SourceId("jsx-ast-truncated-expression")
  let result = @jsx.parse_ast(source_id, "<p>{foo.bar(")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="2")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(tag="p", attrs=[], children=[
        @jsx.JsxNode::ExprSpan(raw="foo.bar("),
      ]),
    ]),
  )
}

///|
test "fold mismatched close keeps open tag names" {
  // Codex post-implementation-review case: the unwind CST for
  // <div><span></div> leaves span's node holding only a zero-width error
  // placeholder while div claims the close tag — both elements must fold
  // with their OPEN tag's name (first direct TagNameToken).
  let source_id = @diagnostic.SourceId("jsx-ast-mismatched-close")
  let result = @jsx.parse_ast(source_id, "<div><span></div>")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="1")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(tag="div", attrs=[], children=[
        @jsx.JsxNode::Element(tag="span", attrs=[], children=[]),
      ]),
    ]),
  )
}

///|
test "fold minimum-length attribute strings" {
  // Codex post-implementation-review case: attr_string_content's bounds at
  // the two lexer-minimal token texts — `""` (terminated, len 2) and `"`
  // (unterminated, len 1) — both fold to the empty string.
  let source_id = @diagnostic.SourceId("jsx-ast-minimum-attribute-strings")
  let closed = @jsx.parse_ast(source_id, "<div a=\"\"/>")
  let (closed_ast, closed_diags) = closed
  inspect(closed_diags.length(), content="0")
  @debug.assert_eq(
    closed_ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(
        tag="div",
        attrs=[
          @jsx.JsxAttr::JsxAttr(
            name="a",
            value=@jsx.JsxAttrValue::StringLit(""),
          ),
        ],
        children=[],
      ),
    ]),
  )
  let open_ = @jsx.parse_ast(source_id, "<div a=\"")
  let (open_ast, open_diags) = open_
  inspect(open_diags.length(), content="2")
  @debug.assert_eq(
    open_ast,
    @jsx.JsxNode::Root(children=[
      @jsx.JsxNode::Element(
        tag="div",
        attrs=[
          @jsx.JsxAttr::JsxAttr(
            name="a",
            value=@jsx.JsxAttrValue::StringLit(""),
          ),
        ],
        children=[],
      ),
    ]),
  )
}

///|
test "fold error recovery artifacts" {
  let source_id = @diagnostic.SourceId("jsx-ast-error-recovery")
  let result = @jsx.parse_ast(source_id, "</span>")
  let (ast, diagnostics) = result
  inspect(diagnostics.length(), content="1")
  @debug.assert_eq(
    ast,
    @jsx.JsxNode::Root(children=[@jsx.JsxNode::Error("</span>")]),
  )
}

///|
test "derive_ast with ReadOnlyArray JsxNode backdates on trivia and no-op edits" {
  let id = @diagnostic.SourceId("jsx-derive-ast-backdate")
  let source = "<div id=\"a\"><span/></div>"
  let parser = @reactive.ReactiveParser(source, @jsx.jsx_language, source_id=id)
  let mut fold_calls = 0
  let ast = parser.derive_ast(fn(node, recurse) {
    fold_calls += 1
    @jsx.jsx_fold_node(node, recurse)
  })
  let mut downstream_runs = 0
  let root_children = @incr.Derived(
    parser.runtime(),
    () => {
      downstream_runs += 1
      match ast.read_or_abort() {
        Root(children~) => children.length()
        _ => 0
      }
    },
    label="jsx_root_children",
  )
  assert_eq(root_children.read_or_abort(), 1)
  assert_eq(downstream_runs, 1)

  // Attribute whitespace-only edit: AST is structurally equal so downstream backdates.
  let trivia_edit = try! @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[@text_change.Edit::{ start: 4, end: 5, text: "   ", }],
  )
  try! parser.apply_changes(trivia_edit)
  assert_eq(root_children.read_or_abort(), 1)
  assert_eq(downstream_runs, 1)

  // Identical source replacement: syntax_view backdates and skips fold.
  let fold_calls_before_noop = fold_calls
  parser.replace_source(parser.source().read_or_abort())
  assert_eq(root_children.read_or_abort(), 1)
  assert_eq(downstream_runs, 1)
  assert_eq(fold_calls, fold_calls_before_noop)
}

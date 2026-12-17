///|
priv struct TestEdit {
  start : Int32
  old_len : Int32
  new_len : Int32
}

///|
#warnings("-unused_value")
fn TestEdit::TestEdit(
  start : Int32,
  old_len : Int32,
  new_len : Int32,
) -> TestEdit {
  { start, old_len, new_len, }
}

///|
#warnings("-unused_value")
fn TestEdit::insert(pos : Int32, len : Int32) -> TestEdit {
  { start: pos, old_len: 0, new_len: len, }
}

///|
#warnings("-unused_value")
fn TestEdit::delete(start : Int32, end : Int32) -> TestEdit {
  { start, old_len: end - start, new_len: 0, }
}

///|
#warnings("-unused_value")
fn TestEdit::replace(
  start : Int32,
  old_end : Int32,
  new_end : Int32,
) -> TestEdit {
  { start, old_len: old_end - start, new_len: new_end - start, }
}

///|
#warnings("-unused_value")
fn test_edit_to_changes(
  old_source : String,
  edit : TestEdit,
  new_source : String,
) -> @text_change.ChangeSet {
  let inserted = new_source
    .unsafe_view(start=edit.start, end=edit.start + edit.new_len)
    .to_owned()
  @text_change.ChangeSet(source_length=old_source.length(), changes=[
    @text_change.ReplaceRange(
      start=edit.start,
      delete_len=edit.old_len,
      inserted~,
    ),
  ]) catch {
    e => abort("invalid TestEdit: " + @debug.to_string(e))
  }
}

///|
#warnings("-unused_value")
fn apply_test_edit(
  parser : @reactive.ReactiveParser,
  edit : TestEdit,
  new_source : String,
) -> Unit {
  let old_source = parser.current_snapshot().source
  let changes = test_edit_to_changes(old_source, edit, new_source)
  parser.apply_changes(changes) catch {
    e => abort("apply_changes failed: " + @debug.to_string(e))
  }
}

///|
#warnings("-unused_value")
fn apply_imperative_test_edit(
  parser : @loom.Parser,
  edit : TestEdit,
  new_source : String,
) -> @loom.ParseSnapshot {
  let old_source = parser.snapshot().source
  let changes = test_edit_to_changes(old_source, edit, new_source)
  parser.apply_changes(changes) catch {
    e => abort("apply_changes failed: " + @debug.to_string(e))
  }
}

///|
#warnings("-unused_value")
fn parser_block_ast(parser : @reactive.ReactiveParser) -> @ast.Block {
  let snap = parser.snapshot().read_or_abort()
  @markdown.parse(snap.source, source_id=snap.source_id).to_block()
}

///|
#warnings("-unused_value")
fn assert_test_edit_matches_full_parse(
  source_id : @diagnostic.SourceId,
  _label : String,
  old_source : String,
  edit : TestEdit,
  new_source : String,
  language : @loom.Language[@token.Token, @syntax.SyntaxKind],
) -> Int32 raise {
  let changes = test_edit_to_changes(old_source, edit, new_source)
  @testing.assert_changes_match_full_parse(
    source_id, old_source, changes, language,
  )
}

///|
#warnings("-unused_value")
fn TestEdit::old_end(self : TestEdit) -> Int32 {
  self.start + self.old_len
}

///|
#warnings("-unused_value")
fn TestEdit::new_end(self : TestEdit) -> Int32 {
  self.start + self.new_len
}

///|
#warnings("-unused_value")
fn syntax_block_ast(syntax : @seam.SyntaxNode) -> @ast.Block {
  @ir.to_block(
    @ir.from_syntax(@diagnostic.SourceId("markdown-test"), syntax),
    source=syntax.text(),
  )
}

///|
#warnings("-unused_value")
fn test_lexer_diagnostic_at(
  source_id : @diagnostic.SourceId,
  message : String,
  start : Int32,
  end : Int32,
  code : String,
) -> @diagnostic.Diagnostic {
  let range = @diagnostic.TextRange::from_offsets(start, end) catch {
    _ => abort("invalid diagnostic range")
  }
  @diagnostic.Diagnostic(
    severity=@diagnostic.DiagnosticSeverity::Error,
    origin=@diagnostic.DiagnosticOrigin("lexer"),
    code=Some(@diagnostic.DiagnosticCode(code)),
    message~,
    labels=[
      @diagnostic.DiagnosticLabel(
        @diagnostic.LabelStyle::Primary,
        @diagnostic.SourceSpan(source_id, range),
        Some(message),
      ),
    ],
  )
}

///|
#warnings("-unused_value")
fn ir_kind_tag(node : @ir.Node) -> String {
  match node.view() {
    Document => "Document"
    Heading(..) => "Heading"
    Paragraph => "Paragraph"
    BlockQuote => "BlockQuote"
    UnorderedList(..) => "UnorderedList"
    OrderedList(..) => "OrderedList"
    ListItem(..) => "ListItem"
    OrderedListItem(..) => "OrderedListItem"
    CodeBlock(..) => "CodeBlock"
    HtmlBlock(..) => "HtmlBlock"
    ThematicBreak => "ThematicBreak"
    Text(..) => "Text"
    Strong => "Bold"
    Emphasis => "Italic"
    InlineCode(..) => "InlineCode"
    Link(..) => "Link"
    Image(..) => "Image"
    Autolink(..) => "Autolink"
    InlineHtml(..) => "InlineHtml"
    SoftBreak => "SoftBreak"
    HardBreak(..) => "HardBreak"
    Unsupported(..) => "Unsupported"
    Raw(..) => "Raw"
    Recovered(..) => "Recovered"
    @ir.View::.. => "Unknown"
  }
}

///|
#warnings("-unused_value")
fn ir_text_value(node : @ir.Node) -> String? {
  match node.view() {
    Text(value~)
    | InlineCode(value~)
    | CodeBlock(value~, ..)
    | HtmlBlock(value~)
    | InlineHtml(value~)
    | Raw(value~)
    | Recovered(value~) => Some(value)
    Autolink(display~, ..) => Some(display)
    _ => None
  }
}

///|
#warnings("-unused_value")
fn ir_heading_depth(node : @ir.Node) -> Int32? {
  match node.view() {
    Heading(depth~) => Some(depth)
    _ => None
  }
}

///|
#warnings("-unused_value")
fn ir_spread(node : @ir.Node) -> Bool? {
  match node.view() {
    UnorderedList(spread~, ..)
    | OrderedList(spread~, ..)
    | ListItem(spread~, ..)
    | OrderedListItem(spread~, ..) => Some(spread)
    _ => None
  }
}

///|
#warnings("-unused_value")
fn ir_list_marker(node : @ir.Node) -> @token.UnorderedListMarker? {
  match node.view() {
    UnorderedList(marker~, ..) | ListItem(marker~, ..) => marker
    _ => None
  }
}

///|
#warnings("-unused_value")
fn ir_is_raw(node : @ir.Node) -> Bool {
  match node.view() {
    Raw(..) => true
    _ => false
  }
}

///|
#warnings("-unused_value")
fn ir_is_recovered(node : @ir.Node) -> Bool {
  match node.view() {
    Recovered(..) => true
    _ => false
  }
}

///|
#warnings("-unused_value")
fn ir_is_unsupported(node : @ir.Node) -> Bool {
  match node.view() {
    Unsupported(..) => true
    _ => false
  }
}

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
  @text_change.ChangeSet::without_source(old_length=old_source.length(), edits=[
    @text_change.Edit::{
      start: edit.start,
      end: edit.start + edit.old_len,
      text: inserted,
    },
  ]) catch {
    e => abort("invalid TestEdit: " + @debug.to_string(e))
  }
}

///|
#warnings("-unused_value")
fn apply_test_edit(
  parser : @loom.Parser,
  edit : TestEdit,
  new_source : String,
) -> Unit {
  let old_source = parser.snapshot().source
  let changes = test_edit_to_changes(old_source, edit, new_source)
  ignore(
    parser.apply_changes(changes) catch {
      e => abort("apply_changes failed: " + @debug.to_string(e))
    },
  )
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
    old_source,
    changes,
    language,
    source_id~,
  )
}

///|
#warnings("-unused_value")
fn wbtest_lexer_diagnostic_at(
  source_id : @diagnostic.SourceId,
  start : Int32,
  end : Int32,
  message : String,
) -> @diagnostic.Diagnostic {
  let range = @diagnostic.TextRange::from_offsets(start, end) catch {
    _ => abort("invalid diagnostic range")
  }
  @diagnostic.Diagnostic(
    severity=@diagnostic.DiagnosticSeverity::Error,
    origin=@diagnostic.DiagnosticOrigin("lexer"),
    code=@diagnostic.DiagnosticCode("lex-error"),
    message~,
    labels=[
      @diagnostic.DiagnosticLabel(
        @diagnostic.LabelStyle::Primary,
        @diagnostic.SourceSpan(source_id, range),
        message~,
      ),
    ],
  )
}

///|
#warnings("-unused_value")
fn wbtest_build_starts(
  tokens : Array[@loom.TokenInfo[@token.Token]],
) -> Array[Int32] {
  let starts : Array[Int32] = Array(capacity=tokens.length())
  let mut offset = 0
  for info in tokens {
    starts.push(offset)
    offset += info.len
  }
  starts
}

///|
#warnings("-unused_value")
fn Node::kind_tag(self : Node) -> String {
  match self.node {
    Document(_) => "Document"
    Heading(_, _, _) => "Heading"
    Paragraph(_, _) => "Paragraph"
    BlockQuote(_) => "BlockQuote"
    UnorderedList(_, _, _) => "UnorderedList"
    OrderedList(_, _, _) => "OrderedList"
    ListItem(_, _, _, _, _) => "ListItem"
    OrderedListItem(_, _, _, _, _) => "OrderedListItem"
    CodeBlock(_, _, _) => "CodeBlock"
    HtmlBlock(_, _) => "HtmlBlock"
    ThematicBreak => "ThematicBreak"
    Text(_) => "Text"
    Bold(_, _) => "Bold"
    Italic(_, _) => "Italic"
    InlineCode(_, _) => "InlineCode"
    Link(_, _, _, _) => "Link"
    Image(_, _, _, _) => "Image"
    Autolink(_, _, _, _, _) => "Autolink"
    InlineHtml(_, _) => "InlineHtml"
    SoftBreak => "SoftBreak"
    HardBreak(_) => "HardBreak"
    Unsupported(_) => "Unsupported"
    Raw(_, _) => "Raw"
    Recovered(_, _) => "Recovered"
  }
}

///|
#warnings("-unused_value")
fn Node::text_value(self : Node) -> String? {
  match self.node {
    Text(value)
    | Autolink(_, value, _, _, _)
    | InlineHtml(value, _)
    | Raw(value, _) => Some(value)
    _ => None
  }
}

///|
#warnings("-unused_value")
fn Node::is_raw(self : Node) -> Bool {
  match self.node {
    Raw(_, _) => true
    _ => false
  }
}

///|
#warnings("-unused_value")
fn Node::is_recovered(self : Node) -> Bool {
  match self.node {
    Recovered(_, _) => true
    _ => false
  }
}

///|
#warnings("-unused_value")
fn Node::is_unsupported(self : Node) -> Bool {
  match self.node {
    Unsupported(_) => true
    _ => false
  }
}

///|
fn Node::link(
  children : Array[Node],
  destination : String,
  origin : Origin,
  label_origin : Origin?,
  destination_origin : Origin?,
) -> Node {
  Node::link_with_metadata(
    children,
    destination,
    None,
    LinkReferenceForm::Inline,
    origin,
    label_origin,
    None,
    destination_origin,
    None,
  )
}

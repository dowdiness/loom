///|
#derive(Eq, Debug)
priv struct TestEdit {
  start : Int32
  old_len : Int32
  new_len : Int32
}

///|
#warnings("-unused_value")
fn TestEdit::new(start : Int32, old_len : Int32, new_len : Int32) -> TestEdit {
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
fn parser_block_ast(parser : @reactive.ReactiveParser) -> Block {
  let snap = parser.snapshot().read_or_abort()
  fold_markdown_syntax_with_source(snap.syntax, snap.source)
}

///|
#warnings("-unused_value")
fn assert_test_edit_matches_full_parse(
  source_id : @diagnostic.SourceId,
  _label : String,
  old_source : String,
  edit : TestEdit,
  new_source : String,
  language : @loom.Language[Token, SyntaxKind],
) -> Int32 raise {
  let changes = test_edit_to_changes(old_source, edit, new_source)
  @testing.assert_changes_match_full_parse(
    source_id, old_source, changes, language,
  )
}

///|
#warnings("-unused_value")
fn wbtest_tokenize_with_modes(
  step_fn : (String, Int32, MarkdownLexMode) -> (
    @loom.LexStep[Token],
    MarkdownLexMode,
  ),
  source : String,
) -> (Array[@loom.TokenInfo[Token]], Array[MarkdownLexMode]) {
  let tokens : Array[@loom.TokenInfo[Token]] = []
  let modes : Array[MarkdownLexMode] = []
  let mut pos = 0
  let mut mode = MarkdownLexMode::LineStart
  while pos < source.length() {
    modes.push(mode)
    let (step, next_mode) = step_fn(source, pos, mode)
    match step {
      @loom.LexStep::Token(tok, len~) => {
        tokens.push(@loom.TokenInfo(tok, len~))
        pos += len
        mode = next_mode
      }
      @loom.LexStep::Invalid(offset~, len~, message~) => {
        tokens.push(@loom.TokenInfo(Error(message), len=offset + len))
        pos += offset + len
        mode = next_mode
      }
      @loom.LexStep::Incomplete(expected~) => {
        tokens.push(@loom.TokenInfo(Error(expected), len=source.length() - pos))
        break
      }
      @loom.LexStep::Done => break
    }
  }
  modes.push(mode)
  tokens.push(@loom.TokenInfo(EOF, len=0))
  (tokens, modes)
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
    code=Some(@diagnostic.DiagnosticCode("lex-error")),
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
fn wbtest_build_starts(tokens : Array[@loom.TokenInfo[Token]]) -> Array[Int32] {
  let starts : Array[Int32] = Array(capacity=tokens.length())
  let mut offset = 0
  for info in tokens {
    starts.push(offset)
    offset += info.len
  }
  starts
}

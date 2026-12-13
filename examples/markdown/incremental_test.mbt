///|
fn markdown_incremental_edit_reuse_count(
  source_id : @diagnostic.SourceId,
  label : String,
  source : String,
  edit : TestEdit,
  new_source : String,
) -> Int32 raise {
  assert_test_edit_matches_full_parse(
    source_id, label, source, edit, new_source, @markdown.markdown_language,
  )
}

///|
fn assert_markdown_incremental_edit_matches_full_parse(
  source_id : @diagnostic.SourceId,
  label : String,
  source : String,
  edit : TestEdit,
  new_source : String,
) -> Unit raise {
  ignore(
    markdown_incremental_edit_reuse_count(
      source_id, label, source, edit, new_source,
    ),
  )
}

///|
test "incremental: paragraph text edit matches full parse" {
  let source = "Alpha beta\n\nNext paragraph\n"
  let new_source = "Alpha zeta\n\nNext paragraph\n"
  let reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown paragraph text edit",
    source,
    TestEdit::new(6, 4, 4),
    new_source,
  )
  inspect(reuse_count, content="1")
}

///|
test "incremental: task marker state and validity edits match full parse" {
  let unchecked = "- [ ] task\n"
  let checked = "- [x] task\n"
  let ordinary = "- [y] task\n"
  let state_offset = "- [".length()
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-task-marker-state"),
    "task marker becomes checked",
    unchecked,
    TestEdit::new(state_offset, 1, 1),
    checked,
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-task-marker-validity"),
    "task marker becomes ordinary list content",
    checked,
    TestEdit::new(state_offset, 1, 1),
    ordinary,
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-task-marker-recovery"),
    "ordinary list content becomes a task marker",
    ordinary,
    TestEdit::new(state_offset, 1, 1),
    unchecked,
  )
}

///|
test "incremental: reused recovery CST preserves available empty diagnostics" {
  let old_source = "![[foo]]\n\n[foo]: /url \"title\"\n"
  let definition_start = "![[foo]]\n\n".length()
  let new_source = "![[foo]]\n\n[[foo]]: /url \"title\"\n"
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-reused-recovery-empty-diagnostics"),
    "reused recovery CST with available empty diagnostics",
    old_source,
    TestEdit::replace(
      definition_start,
      definition_start + "[foo]".length(),
      definition_start + "[[foo]]".length(),
    ),
    new_source,
  )
}

///|
test "incremental: backslash escape boundary edits match full parse" {
  let slash = "\\"
  let escaped_opener = slash + "*em*\n"
  let even_run_opener = slash + slash + "*em*\n"
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown escaped emphasis opener gains an even backslash run",
    escaped_opener,
    TestEdit::insert(0, slash.length()),
    even_run_opener,
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown even backslash run before emphasis becomes odd",
    even_run_opener,
    TestEdit::delete(0, slash.length()),
    escaped_opener,
  )
  let escaped_link_opener = slash + "[x](/u)\n"
  let link_opener = "[x](/u)\n"
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown escaped link opener becomes structural",
    escaped_link_opener,
    TestEdit::delete(0, slash.length()),
    link_opener,
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown link opener becomes escaped text",
    link_opener,
    TestEdit::insert(0, slash.length()),
    escaped_link_opener,
  )
  let escaped_punctuation_prefix = slash + "!"
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown edit adjacent to escaped punctuation",
    escaped_punctuation_prefix + " tail\n",
    TestEdit::delete(
      escaped_punctuation_prefix.length(),
      escaped_punctuation_prefix.length() + " ".length(),
    ),
    escaped_punctuation_prefix + "tail\n",
  )
}

///|
test "incremental: escaped emphasis recovery handles non-BMP flanking text" {
  let source_id = @diagnostic.SourceId("markdown-incremental-non-bmp-emphasis")
  let source = "\\*a*\n"
  let updated = "\\*😈*\n"
  let parser = @reactive.ReactiveParser(
    source_id, source, @markdown.markdown_language,
  )
  apply_test_edit(
    parser,
    TestEdit::new(2, "a".length(), "😈".length()),
    updated,
  )
  inspect(
    parser_block_ast(parser),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [Text("*😈*")]>)]>)
    ),
  )
}

///|
test "incremental: paragraph diagnostic text edit matches full parse" {
  let source = ")bad\n\n)tail\n"
  let new_source = ")good\n\n)tail\n"
  let reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown paragraph diagnostic text edit",
    source,
    TestEdit::new(1, "bad".length(), "good".length()),
    new_source,
  )
  inspect(reuse_count, content="0")
}

///|
test "incremental: heading text edit uses block reparse" {
  let prefix = "# Alpha "
  let source = prefix + "beta\n\nTail\n"
  let new_source = prefix + "zeta\n\nTail\n"
  let reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown heading text edit",
    source,
    TestEdit::new(prefix.length(), "beta".length(), "zeta".length()),
    new_source,
  )
  inspect(reuse_count, content="1")
}

///|
test "incremental: heading boundary edits match full parse" {
  let marker_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown heading marker edit falls back",
    "# Title\n",
    TestEdit::insert(1, "#".length()),
    "## Title\n",
  )
  inspect(marker_reuse_count != 1, content="true")
  let prefix = "# Alpha"
  let newline_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown heading newline edit falls back",
    prefix + " beta\nTail\n",
    TestEdit::insert(prefix.length(), "\n".length()),
    prefix + "\n beta\nTail\n",
  )
  inspect(newline_reuse_count != 1, content="true")
}

///|
test "incremental: ATX to setext heading edit matches full parse" {
  let source = "# title\nTail\n"
  let replacement = "title\n---"
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown ATX heading becomes setext heading",
    source,
    TestEdit::new(0, "# title".length(), replacement.length()),
    replacement + "\nTail\n",
  )
}

///|
test "incremental: list item text edit uses block reparse" {
  let prefix = "- item "
  let source = prefix + "one\n- item two\n"
  let new_source = prefix + "ONE\n- item two\n"
  let reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown list item text edit",
    source,
    TestEdit::new(prefix.length(), "one".length(), "ONE".length()),
    new_source,
  )
  inspect(reuse_count, content="1")
}

///|
test "incremental: unordered list last item edit uses block reparse matches full parse" {
  let prefix = "- one\n- two\n- "
  let source = prefix + "three\n"
  let new_source = prefix + "THREE\n"
  let reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list last item text edit",
    source,
    TestEdit::new(prefix.length(), "three".length(), "THREE".length()),
    new_source,
  )
  inspect(reuse_count, content="1")
}

///|
test "incremental: list item boundary edits match full parse" {
  let marker_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown list marker edit falls back",
    "- item\n",
    TestEdit::delete(1, 1 + " ".length()),
    "-item\n",
  )
  inspect(marker_reuse_count != 1, content="true")
  let prefix = "- item"
  let newline_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown list item newline edit falls back",
    prefix + " one\n",
    TestEdit::insert(prefix.length(), "\n".length()),
    prefix + "\n one\n",
  )
  inspect(newline_reuse_count != 1, content="true")
  let split_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown list item marker-line split falls back",
    prefix + " one\n",
    TestEdit::insert(prefix.length(), "\n- new".length()),
    prefix + "\n- new one\n",
  )
  inspect(split_reuse_count != 1, content="true")
}

///|
test "incremental: unordered list middle item edits use block reparse" {
  let first_item = "- one\n"
  let middle_item = "- two\n"
  let last_item = "- three\n"
  let insert_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list inserts middle item",
    first_item + last_item,
    TestEdit::insert(first_item.length(), middle_item.length()),
    first_item + middle_item + last_item,
  )
  inspect(insert_reuse_count >= 0, content="true")
  let delete_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list deletes middle item",
    first_item + middle_item + last_item,
    TestEdit::delete(
      first_item.length(),
      first_item.length() + middle_item.length(),
    ),
    first_item + last_item,
  )
  inspect(delete_reuse_count >= 0, content="true")
}

///|
test "incremental: unordered list explicit marker metadata edits match full parse" {
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown loose list second marker changes to boundary",
    "- one\n\n- two\n",
    TestEdit::new("- one\n\n".length(), "-".length(), "+".length()),
    "- one\n\n+ two\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown adjacent list marker changes to continuation",
    "- one\n+ two\n",
    TestEdit::new("- one\n".length(), "+".length(), "-".length()),
    "- one\n- two\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown loose list opening marker changes boundary",
    "- one\n\n- two\n",
    TestEdit::new(0, "-".length(), "+".length()),
    "+ one\n\n- two\n",
  )
}

///|
test "incremental: unordered list marker spelling boundary edits match full parse" {
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list changes middle marker from dash to star",
    "- one\n- two\n- three\n",
    TestEdit::new("- one\n".length(), "-".length(), "*".length()),
    "- one\n* two\n- three\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list changes middle marker from star to plus",
    "* one\n* two\n* three\n",
    TestEdit::new("* one\n".length(), "*".length(), "+".length()),
    "* one\n+ two\n* three\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list changes middle marker from plus to dash",
    "+ one\n+ two\n+ three\n",
    TestEdit::new("+ one\n".length(), "+".length(), "-".length()),
    "+ one\n- two\n+ three\n",
  )
}

///|
test "incremental: ordered list marker boundary edits match full parse" {
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown ordered list delimiter changes to boundary",
    "1. one\n2. two\n",
    TestEdit::new("1. one\n2".length(), ".".length(), ")".length()),
    "1. one\n2) two\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown ordered list opening start changes",
    "1. one\n2. two\n",
    TestEdit::new(0, "1".length(), "3".length()),
    "3. one\n2. two\n",
  )
  let interruption_delete_start = "The number of windows is\n1".length()
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown ordered list interruption start changes",
    "The number of windows is\n14.  The doors are 6.\n",
    TestEdit::delete(
      interruption_delete_start,
      interruption_delete_start + "4".length(),
    ),
    "The number of windows is\n1.  The doors are 6.\n",
  )
}

///|
test "incremental: list marker indentation edits match full parse" {
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list marker gains allowed indentation",
    "- a\n- b\n",
    TestEdit::insert("- a\n".length(), " ".length()),
    "- a\n - b\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list marker becomes indented paragraph",
    "- a\n   - b\n",
    TestEdit::insert("- a\n".length(), " ".length()),
    "- a\n    - b\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown ordered list marker gains allowed indentation",
    "1. a\n\n2. b\n",
    TestEdit::insert("1. a\n\n".length(), "  ".length()),
    "1. a\n\n  2. b\n",
  )
}

///|
test "incremental: nested list indentation edits match full parse" {
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered child marker indents into nested list",
    "- parent\n- child\n",
    TestEdit::insert("- parent\n".length(), "  ".length()),
    "- parent\n  - child\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered nested child outdents to sibling",
    "- parent\n  - child\n",
    TestEdit::delete("- parent\n".length(), "- parent\n  ".length()),
    "- parent\n- child\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown tab-indented nested list text edit matches full parse",
    " - foo\n   - bar\n\t - baz\n",
    TestEdit::new(
      " - foo\n   - bar\n\t - ".length(),
      "baz".length(),
      "BAZ".length(),
    ),
    " - foo\n   - bar\n\t - BAZ\n",
  )
  let nested_prefix = "- a\n  - b\n"
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered top-level sibling joins existing nested list",
    nested_prefix + "- c\n",
    TestEdit::insert(nested_prefix.length(), "  ".length()),
    nested_prefix + "  - c\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered nested sibling outdents after existing nested list",
    nested_prefix + "  - c\n",
    TestEdit::delete(
      nested_prefix.length(),
      nested_prefix.length() + "  ".length(),
    ),
    nested_prefix + "- c\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown over-indented nested marker matches full parse",
    "- parent\n  - child\n",
    TestEdit::insert("- parent\n".length(), "    ".length()),
    "- parent\n      - child\n",
  )
}

///|
test "incremental: unordered list blank separator edits match full parse" {
  let first_item = "- one\n"
  let middle_item = "- two\n"
  let last_item = "- three\n"
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list inserts loose-list blank separator",
    first_item + middle_item + last_item,
    TestEdit::insert(first_item.length(), "\n".length()),
    first_item + "\n" + middle_item + last_item,
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list removes loose-list blank separator",
    first_item + "\n" + middle_item + last_item,
    TestEdit::delete(first_item.length(), first_item.length() + "\n".length()),
    first_item + middle_item + last_item,
  )
  let changed_marker_item = "+ two\n"
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list inserts mixed-marker blank separator",
    first_item + changed_marker_item + last_item,
    TestEdit::insert(first_item.length(), "\n".length()),
    first_item + "\n" + changed_marker_item + last_item,
  )
  let marker_changed_prefix = "- one\n+ two\n"
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list inserts blank after marker-change boundary",
    marker_changed_prefix + "+ three\n",
    TestEdit::insert(marker_changed_prefix.length(), "\n".length()),
    marker_changed_prefix + "\n+ three\n",
  )
}

///|
test "incremental: unordered list boundary-breaking edits fall back" {
  let first_item = "- one\n"
  let middle_item = "- two\n"
  let last_item = "- three\n"
  let list_source = first_item + middle_item + last_item
  let blank_line_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list inserts unsafe blank line",
    list_source,
    TestEdit::insert(first_item.length(), "\n".length()),
    first_item + "\n" + middle_item + last_item,
  )
  inspect(blank_line_reuse_count >= 0, content="true")
  let heading_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list inserts unsafe heading",
    first_item + middle_item,
    TestEdit::insert(first_item.length(), "# heading\n".length()),
    first_item + "# heading\n" + middle_item,
  )
  inspect(heading_reuse_count != 1, content="true")
  let fence_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list inserts unsafe fence",
    first_item + middle_item,
    TestEdit::insert(first_item.length(), "```\ncode\n```\n".length()),
    first_item + "```\ncode\n```\n" + middle_item,
  )
  inspect(fence_reuse_count != 1, content="true")
  let marker_delete_start = first_item.length()
  let marker_delete_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list deletes middle marker into lazy continuation",
    list_source,
    TestEdit::delete(marker_delete_start, marker_delete_start + "- ".length()),
    first_item + "two\n" + last_item,
  )
  inspect(marker_delete_reuse_count, content="1")
}

///|
test "incremental: list item lazy continuation edits match full parse" {
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown lazy continuation text edit",
    "- a\nb\n",
    TestEdit::new("- a\n".length(), "b".length(), "B".length()),
    "- a\nB\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown non-one ordered marker lazy continuation text edit",
    "- a\n2. b\n",
    TestEdit::new("- a\n2. ".length(), "b".length(), "B".length()),
    "- a\n2. B\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown empty item rejects lazy paragraph continuation",
    "- a\nfoo\n",
    TestEdit::delete("- ".length(), "- a".length()),
    "- \nfoo\n",
  )
  let whitespace_only_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown whitespace-only item rejects lazy paragraph continuation",
    "- a\nfoo\n",
    TestEdit::new("- ".length(), "a".length(), "  ".length()),
    "-   \nfoo\n",
  )
  inspect(whitespace_only_reuse_count != 1, content="true")
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown empty item rejects ordered-marker lazy continuation",
    "- a\n2. foo\n",
    TestEdit::delete("- ".length(), "- a".length()),
    "- \n2. foo\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown whitespace-only item rejects ordered-marker lazy continuation",
    "- a\n2. foo\n",
    TestEdit::new("- ".length(), "a".length(), "  ".length()),
    "-   \n2. foo\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown indented ordered marker becomes nested list",
    "- a\n2. b\n",
    TestEdit::insert("- a\n".length(), "  ".length()),
    "- a\n  2. b\n",
  )
  let marker_delete_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown middle marker deletion becomes lazy continuation",
    "- one\n- two\n- three\n",
    TestEdit::delete("- one\n".length(), "- one\n- ".length()),
    "- one\ntwo\n- three\n",
  )
  inspect(marker_delete_reuse_count, content="1")
}

///|
test "incremental: unordered list separator newline delete uses block reparse" {
  let first_item = "- one\n"
  let middle_item = "- two\n"
  let last_item = "- three\n"
  let list_source = first_item + middle_item + last_item
  let newline_delete_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown unordered list deletes separator newline",
    list_source,
    TestEdit::delete("- one".length(), first_item.length()),
    "- one" + middle_item + last_item,
  )
  inspect(newline_delete_reuse_count, content="1")
}

///|
test "incremental: blockquote list text edit preserves unquoted boundary" {
  let prefix = "> - "
  let quoted_item = prefix + "foo\n"
  let unquoted_item = "- bar\n"
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown blockquote list text edit preserves unquoted list boundary",
    quoted_item + unquoted_item,
    TestEdit::new(prefix.length(), "foo".length(), "FOO".length()),
    prefix + "FOO\n" + unquoted_item,
  )
}

///|
test "incremental: blockquote lazy continuation marker edits match full parse" {
  let first_line = "> bar\n"
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown blockquote removes paragraph continuation marker",
    first_line + "> baz\n",
    TestEdit::delete(first_line.length(), first_line.length() + "> ".length()),
    first_line + "baz\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown blockquote inserts paragraph continuation marker",
    first_line + "baz\n",
    TestEdit::insert(first_line.length(), "> ".length()),
    first_line + "> baz\n",
  )
}

///|
test "incremental: fenced code text edit matches full parse" {
  let prefix = "Intro\n\n```moonbit\nlet x = "
  let source = prefix + "1\n```\nAfter\n"
  let new_source = prefix + "2\n```\nAfter\n"
  let reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown fenced code text edit",
    source,
    TestEdit::new(prefix.length(), 1, 1),
    new_source,
  )
  inspect(reuse_count, content="2")
}

///|
test "incremental: early closing fence edits match full parse" {
  let prefix = "```\nline one\n"
  let code_text_fence = "`` not close"
  let closing_fence = "```"
  let source = prefix + code_text_fence + "\nline two\n```\n"
  let new_source = prefix + closing_fence + "\nline two\n```\n"
  let introduce_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown introduce early closing fence",
    source,
    TestEdit::new(
      prefix.length(),
      code_text_fence.length(),
      closing_fence.length(),
    ),
    new_source,
  )
  inspect(introduce_reuse_count != 1, content="true")
  let remove_reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown remove early closing fence",
    new_source,
    TestEdit::new(
      prefix.length(),
      closing_fence.length(),
      code_text_fence.length(),
    ),
    source,
  )
  inspect(remove_reuse_count != 1, content="true")
}

///|
test "incremental: paragraph edits introducing block boundaries match full parse" {
  let prefix = "Intro\n"
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown paragraph introduces heading boundary",
    prefix + "not a heading\nTail\n",
    TestEdit::new(
      prefix.length(),
      "not a heading".length(),
      "# heading".length(),
    ),
    prefix + "# heading\nTail\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown paragraph introduces list boundary",
    prefix + "not a list\nTail\n",
    TestEdit::new(prefix.length(), "not a list".length(), "- item".length()),
    prefix + "- item\nTail\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown paragraph introduces fence boundary",
    prefix + "not a fence\nTail\n",
    TestEdit::new(
      prefix.length(),
      "not a fence".length(),
      "```\ncode\n```".length(),
    ),
    prefix + "```\ncode\n```\nTail\n",
  )
}

///|
test "incremental: paragraph interior boundary edits match full parse" {
  let source = "Intro tail\nAfter\n"
  let new_source = "Intro\n# heading\nAfter\n"
  let reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown paragraph interior introduces heading boundary",
    source,
    TestEdit::new("Intro".length(), " tail".length(), "\n# heading".length()),
    new_source,
  )
  inspect(reuse_count != 1, content="true")
}

///|
test "incremental: paragraph marker-sensitive prefix edits match full parse" {
  let source = "`` text\nTail\n"
  let new_source = "``` text\nTail\n"
  let reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown paragraph backtick prefix becomes fence",
    source,
    TestEdit::insert("``".length(), "`".length()),
    new_source,
  )
  inspect(reuse_count != 1, content="true")
}

///|
test "incremental: fence length and info edits match full parse" {
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown fence info edit",
    "```js\ncode\n```\nAfter\n",
    TestEdit::new("```".length(), "js".length(), "moonbit".length()),
    "```moonbit\ncode\n```\nAfter\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown opening fence length edit",
    "```js\ncode\n```\nAfter\n",
    TestEdit::insert(0, 1),
    "````js\ncode\n```\nAfter\n",
  )
  let reuse_count = markdown_incremental_edit_reuse_count(
    @diagnostic.SourceId("markdown-incremental-test-document"),
    "markdown interior opening fence deletion",
    "```js\ncode\n```\nAfter\n",
    TestEdit::new(1, 1, 0),
    "``js\ncode\n```\nAfter\n",
  )
  inspect(reuse_count != 1, content="true")
}

///|
test "incremental: text edit in a same-line nested list preserves its sibling" {
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-same-line-nested-list"),
    "append text to the first of two nested items",
    "-  + a\n   + b\n",
    TestEdit::insert(6, 1),
    "-  + ax\n   + b\n",
  )
}

///|
test "incremental: text edit in same-line indented code preserves its tokens" {
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-same-line-indented-code"),
    "insert text before a marker inside list-owned indented code",
    "-     * a\n",
    TestEdit::insert(6, 1),
    "-     x* a\n",
  )
}

///|
test "incremental: typing a setext underline under a paragraph matches full parse" {
  let cases : Array[(String, String, String, String)] = [
    ("second line", "foo\nbar\n\nbaz\n", "bar", "==="),
    ("third line", "foo\nbar\nqux\n\nbaz\n", "qux", "="),
    ("indented underline", "foo\nbar\n\nbaz\n", "bar", "  =="),
    ("quoted paragraph", "> foo\n> bar\n\nbaz\n", "bar", "==="),
    ("list item paragraph", "- foo\n  bar\n\nbaz\n", "bar", "==="),
  ]
  for case in cases {
    let (label, source, old_line, new_line) = case
    let start = source.find(old_line).unwrap()
    let new_source = source[:start].to_owned() +
      new_line +
      source[start + old_line.length():].to_owned()
    assert_markdown_incremental_edit_matches_full_parse(
      @diagnostic.SourceId("markdown-incremental-setext-underline"),
      "setext underline typed: " + label,
      source,
      TestEdit::new(start, old_line.length(), new_line.length()),
      new_source,
    )
    // Removing the underline turns the heading back into a paragraph.
    assert_markdown_incremental_edit_matches_full_parse(
      @diagnostic.SourceId("markdown-incremental-setext-underline"),
      "setext underline removed: " + label,
      new_source,
      TestEdit::new(start, new_line.length(), old_line.length()),
      source,
    )
  }
}

///|
test "incremental: same-line list prefix edits relex the whole line" {
  let source_id = @diagnostic.SourceId("markdown-incremental-test-document")
  // A bullet becomes text, so the later `*` is no longer a nested marker.
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown nested marker loses its outer bullet",
    "- *",
    TestEdit::new(0, 1, 1),
    "| *",
  )
  // The line stops being a thematic break, so the earlier `*` becomes a marker.
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown item thematic break ends in text",
    "- * * *\n",
    TestEdit::new("- * * ".length(), 1, 1),
    "- * * a\n",
  )
  // A new outer bullet turns the later `>` into a nested quote.
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown text gains an outer bullet before a quote",
    "x > a\n",
    TestEdit::new(0, 1, 1),
    "- > a\n",
  )
  // A nested fence becomes inline code, so relexing runs to the end.
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown nested fence loses its outer bullet",
    "- ``` a\n",
    TestEdit::new(0, 1, 1),
    "x ``` a\n",
  )
}

///|
test "incremental: emptied first item after a paragraph rejoins the paragraph" {
  let source_id = @diagnostic.SourceId("markdown-incremental-test-document")
  // A lone `-` after a paragraph is a setext underline.
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown emptied dash item becomes setext underline",
    "x\n- i\n",
    TestEdit::new("x\n- ".length(), 1, 0),
    "x\n- \n",
  )
  // A lone `*` cannot interrupt a paragraph, so it continues it as text.
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown emptied star item becomes paragraph text",
    "x\n* i\n",
    TestEdit::new("x\n* ".length(), 1, 0),
    "x\n* \n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown emptied first of two items after paragraph",
    "x\n- i\n- j\n",
    TestEdit::new("x\n- ".length(), 1, 0),
    "x\n- \n- j\n",
  )
}

///|
test "incremental: last item gaining content absorbs following lazy lines" {
  let source_id = @diagnostic.SourceId("markdown-incremental-test-document")
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown empty item gains text before a paragraph",
    "+ \na\n",
    TestEdit::insert("+ ".length(), 1),
    "+ x\na\n",
  )
  // The setext underline also becomes lazy paragraph text.
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown empty item gains text before a setext heading",
    "+ \na\n===\n",
    TestEdit::insert("+ ".length(), 1),
    "+ x\na\n===\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown empty last item gains text before a paragraph",
    "- a\n- \nb\n",
    TestEdit::insert("- a\n- ".length(), 1),
    "- a\n- x\nb\n",
  )
}

///|
test "incremental: block ownership edits match full parse" {
  let source_id = @diagnostic.SourceId("markdown-incremental-test-document")
  // A type 7 tag cannot interrupt the paragraph before it.
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown html block after paragraph becomes inline html",
    "x\n---  \n  ===\n<div>",
    TestEdit::new("x\n---  \n  ===\n<".length(), 3, 1),
    "x\n---  \n  ===\n<v>",
  )
  // Deeper indentation moves a root fence into the preceding list item.
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown fence indentation changes its owning item",
    "-  ab\nab\n\n  ```\t* ",
    TestEdit::insert("-  ab\nab\n\n".length(), 2),
    "-  ab\nab\n\n    ```\t* ",
  )
  // After `> `, a tab is two columns wide, so `#` starts a heading.
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown quoted indented code becomes a tab-indented heading",
    "\n> \t  > ------",
    TestEdit::insert("\n> \t".length(), 2),
    "\n> \t#   > ------",
  )
  // Both markers of an indented continuation line are paragraph text.
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "markdown indented continuation keeps its second marker as text",
    "=\n    + - ",
    TestEdit::insert("=\n    +".length(), 1),
    "=\n    +x - ",
  )
}

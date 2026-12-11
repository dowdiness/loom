///|
fn assert_reference_definition_incremental_parity(
  label : String,
  source : String,
  edit : TestEdit,
  updated : String,
  lookup_label : String?,
  expected_destination : String?,
  expected_html : String,
) -> Unit raise {
  let source_id = @diagnostic.SourceId("markdown-reference-definition-" + label)
  ignore(
    assert_test_edit_matches_full_parse(
      source_id,
      label,
      source,
      edit,
      updated,
      markdown_language,
    ),
  )
  let incremental = @reactive.ReactiveParser(source_id, source, markdown_language)
  apply_test_edit(incremental, edit, updated)
  let fresh = @reactive.ReactiveParser(source_id, updated, markdown_language)
  let incremental_syntax = incremental.syntax_tree().read_or_abort()
  let fresh_syntax = fresh.syntax_tree().read_or_abort()
  let incremental_diagnostics = incremental.diagnostics().read_or_abort()
  let fresh_diagnostics = fresh.diagnostics().read_or_abort()
  assert_eq(incremental_diagnostics, fresh_diagnostics)
  assert_eq(parser_block_ast(incremental), parser_block_ast(fresh))
  let incremental_ir = experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id, incremental_syntax, incremental_diagnostics,
  )
  let fresh_ir = experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id, fresh_syntax, fresh_diagnostics,
  )
  assert_eq(incremental_ir, fresh_ir)
  assert_eq(
    project_markdown_roles(incremental_syntax),
    project_markdown_roles(fresh_syntax),
  )
  assert_eq(
    experimental_markdown_ir_to_mdast_json(incremental_ir),
    experimental_markdown_ir_to_mdast_json(fresh_ir),
  )
  let incremental_html = experimental_markdown_ir_to_commonmark_html(
    incremental_ir,
  )
  assert_eq(
    incremental_html,
    experimental_markdown_ir_to_commonmark_html(fresh_ir),
  )
  inspect(incremental_html, content=expected_html)
  let incremental_table = collect_link_reference_definitions(incremental_syntax)
  let fresh_table = collect_link_reference_definitions(fresh_syntax)
  assert_eq(incremental_table.length(), fresh_table.length())
  match (lookup_label, expected_destination) {
    (Some(normalized_label), Some(destination)) =>
      match
        (
          incremental_table.lookup(normalized_label),
          fresh_table.lookup(normalized_label),
        ) {
        (Some(incremental_definition), Some(fresh_definition)) => {
          assert_eq(
            incremental_definition.normalized_label,
            fresh_definition.normalized_label,
          )
          assert_eq(
            incremental_definition.destination_value,
            fresh_definition.destination_value,
          )
          assert_eq(
            incremental_definition.title_value,
            fresh_definition.title_value,
          )
          assert_eq(
            incremental_definition.definition_origin,
            fresh_definition.definition_origin,
          )
          assert_eq(
            incremental_definition.label_value_origin,
            fresh_definition.label_value_origin,
          )
          assert_eq(
            incremental_definition.destination_value_origin,
            fresh_definition.destination_value_origin,
          )
          assert_eq(
            incremental_definition.title_value_origin,
            fresh_definition.title_value_origin,
          )
          inspect(incremental_definition.destination_value, content=destination)
        }
        _ =>
          fail("expected reference definition in incremental and fresh tables")
      }
    (None, None) => assert_eq(incremental_table.length(), 0)
    _ =>
      fail("lookup label and expected destination must be specified together")
  }
}

///|
test "incremental reference definitions: construction, destruction, duplicate, and label edits match fresh" {
  let tail = "\nTail\n"
  assert_reference_definition_incremental_parity(
    "construct-definition",
    "[foo] /url" + tail,
    TestEdit::insert("[foo]".length(), 1),
    "[foo]: /url" + tail,
    Some("foo"),
    Some("/url"),
    "<p>Tail</p>\n",
  )
  assert_reference_definition_incremental_parity(
    "destroy-definition",
    "[foo]: /url" + tail,
    TestEdit::new("[foo]".length(), 1, 0),
    "[foo] /url" + tail,
    None,
    None,
    "<p>[foo] /url\nTail</p>\n",
  )
  let first_prefix = "[foo]: /first\n[FOO]"
  assert_reference_definition_incremental_parity(
    "construct-duplicate",
    first_prefix + " /second" + tail,
    TestEdit::insert(first_prefix.length(), 1),
    first_prefix + ": /second" + tail,
    Some("foo"),
    Some("/first"),
    "<p>Tail</p>\n",
  )
  assert_reference_definition_incremental_parity(
    "edit-normalized-label",
    "[Foo Bar]: /url" + tail,
    TestEdit::new(1, "Foo Bar".length(), "ΑΓΩ".length()),
    "[ΑΓΩ]: /url" + tail,
    Some("αγω"),
    Some("/url"),
    "<p>Tail</p>\n",
  )
  assert_reference_definition_incremental_parity(
    "construct-block-quote-definition",
    "> [foo]: x)y\n",
    TestEdit::new("> [foo]: x".length(), 1, 1),
    "> [foo]: xay\n",
    Some("foo"),
    Some("xay"),
    "<blockquote>\n</blockquote>\n",
  )
  assert_reference_definition_incremental_parity(
    "destroy-block-quote-definition",
    "> [foo]: xay\n",
    TestEdit::new("> [foo]: x".length(), 1, 1),
    "> [foo]: x)y\n",
    None,
    None,
    "<blockquote>\n<p>[foo]: x)y</p>\n</blockquote>\n",
  )
  let list_paragraph_prefix = "- text\n  [foo]"
  assert_reference_definition_incremental_parity(
    "list-paragraph-does-not-become-definition",
    list_paragraph_prefix + " /url\n",
    TestEdit::insert(list_paragraph_prefix.length(), 1),
    list_paragraph_prefix + ": /url\n",
    None,
    None,
    "<ul>\n<li>text\n[foo]: /url</li>\n</ul>\n",
  )
  let blank_separated_prefix = "- text\n\n  [foo]"
  assert_reference_definition_incremental_parity(
    "blank-separated-list-definition",
    blank_separated_prefix + " /url\n",
    TestEdit::insert(blank_separated_prefix.length(), 1),
    blank_separated_prefix + ": /url\n",
    Some("foo"),
    Some("/url"),
    "<ul>\n<li>\n<p>text</p>\n</li>\n</ul>\n",
  )
  let empty_item_prefix = "-\n  [foo]"
  assert_reference_definition_incremental_parity(
    "empty-list-item-definition",
    empty_item_prefix + " /url\n",
    TestEdit::insert(empty_item_prefix.length(), 1),
    empty_item_prefix + ": /url\n",
    Some("foo"),
    Some("/url"),
    "<ul>\n<li></li>\n</ul>\n",
  )
}

///|
test "incremental reference definitions: official angle, title, and indentation boundaries match fresh" {
  let angle_prefix = "[foo]: <bar>"
  assert_reference_definition_incremental_parity(
    "commonmark-201-angle-boundary",
    angle_prefix + "\n",
    TestEdit::insert(angle_prefix.length(), 5),
    angle_prefix + "(baz)\n",
    None,
    None,
    "<p>[foo]: &lt;bar&gt;(baz)</p>\n",
  )
  let escaped_angle_prefix = "[foo]: <bar\\>ba"
  assert_reference_definition_incremental_parity(
    "escaped-angle-destination",
    escaped_angle_prefix + "x>\n\n[foo]\n",
    TestEdit::new(escaped_angle_prefix.length(), 1, 1),
    escaped_angle_prefix + "z>\n\n[foo]\n",
    Some("foo"),
    Some("bar>baz"),
    "<p><a href=\"bar%3Ebaz\">foo</a></p>\n",
  )
  let escaped_punctuation_prefix = "[foo]: <bar\\*ba"
  assert_reference_definition_incremental_parity(
    "escaped-punctuation-destination",
    escaped_punctuation_prefix + "x>\n\n[foo]\n",
    TestEdit::new(escaped_punctuation_prefix.length(), 1, 1),
    escaped_punctuation_prefix + "z>\n\n[foo]\n",
    Some("foo"),
    Some("bar*baz"),
    "<p><a href=\"bar*baz\">foo</a></p>\n",
  )
  let continuation_prefix = "[foo]: <bar>"
  assert_reference_definition_incremental_parity(
    "commonmark-201-paragraph-continuation-boundary",
    continuation_prefix + "\ncontinued\n",
    TestEdit::insert(continuation_prefix.length(), 5),
    continuation_prefix + "(baz)\ncontinued\n",
    None,
    None,
    "<p>[foo]: &lt;bar&gt;(baz)\ncontinued</p>\n",
  )
  let title_prefix = "[foo]: /url"
  assert_reference_definition_incremental_parity(
    "multiline-title-boundary",
    title_prefix + " \"title\"\n",
    TestEdit::new(title_prefix.length(), 0, 1),
    title_prefix + "\n \"title\"\n",
    Some("foo"),
    Some("/url"),
    "",
  )
  let indentation_prefix = "   [foo]: /url \"title\"\n"
  assert_reference_definition_incremental_parity(
    "commonmark-211-indentation-boundary",
    indentation_prefix,
    TestEdit::insert(3, 1),
    " " + indentation_prefix,
    None,
    None,
    "<pre><code>[foo]: /url &quot;title&quot;\n</code></pre>\n",
  )
}

///|
test "incremental reference definitions: multiline labels and consecutive candidates match fresh" {
  let label_prefix = "[\nfoo\n]: /"
  assert_reference_definition_incremental_parity(
    "multiline-label-edit",
    label_prefix + "one\n",
    TestEdit::new(label_prefix.length(), "one".length(), "two".length()),
    label_prefix + "two\n",
    Some("foo"),
    Some("/two"),
    "",
  )
  let consecutive_prefix = "[foo]: /one\n[bar]: /"
  assert_reference_definition_incremental_parity(
    "consecutive-definition-edit",
    consecutive_prefix + "two\n",
    TestEdit::new(consecutive_prefix.length(), "two".length(), "dos".length()),
    consecutive_prefix + "dos\n",
    Some("bar"),
    Some("/dos"),
    "",
  )
}

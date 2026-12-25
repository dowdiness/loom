///|
fn nested_array_source(depth : Int32, leaf : String) -> String {
  let builder = StringBuilder()
  for _i = 0; _i < depth; _i = _i + 1 {
    builder.write_char('[')
  }
  builder.write_string(leaf)
  for _i = 0; _i < depth; _i = _i + 1 {
    builder.write_char(']')
  }
  builder.to_string()
}

///|
test "incremental: edit value in object matches full reparse" {
  let source_id = @diagnostic.SourceId("json-incremental-object-value")
  let source = "{\"a\": 1}"
  let changes = try! @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[@text_change.Edit::{ start: 6, end: 7, text: "2", }],
  )
  ignore(
    @testing.assert_changes_match_full_parse(
      source,
      changes,
      @json.json_language,
      source_id~,
    ),
  )
}

///|
test "incremental: edit value in array matches full reparse" {
  let source_id = @diagnostic.SourceId("json-incremental-array-value")
  let source = "[1, 2, 3]"
  let changes = try! @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[@text_change.Edit::{ start: 4, end: 5, text: "9", }],
  )
  ignore(
    @testing.assert_changes_match_full_parse(
      source,
      changes,
      @json.json_language,
      source_id~,
    ),
  )
}

///|
test "incremental: edit inside large object reuses unchanged sibling subtrees" {
  let source_id = @diagnostic.SourceId("json-incremental-reuse-siblings")
  let source = "{\"first\": {\"alpha\": [1, 2, 3, 4, 5]}, \"second\": {\"beta\": [6, 7, 8, 9, 10]}}"
  let changes = try! @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[@text_change.Edit::{ start: 21, end: 22, text: "99", }],
  )
  let reused = @testing.assert_changes_match_full_parse(
    source,
    changes,
    @json.json_language,
    source_id~,
  )
  inspect(reused > 0, content="true")
}

///|
test "incremental: nested array beyond max depth stays equivalent" {
  let source_id = @diagnostic.SourceId("json-incremental-deep-nesting")
  let source = nested_array_source(520, "1")
  let leaf_pos = 520
  let changes = try! @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[
      @text_change.Edit::{ start: leaf_pos, end: leaf_pos + 1, text: "2", },
    ],
  )
  ignore(
    @testing.assert_changes_match_full_parse(
      source,
      changes,
      @json.json_language,
      source_id~,
    ),
  )
}

///|
/// Regression for #1084: wrapping an already-deep clean array past the limit
/// must reject reuse and emit the same nesting-limit diagnostics as a full
/// parse. Leading whitespace keeps the inner array strictly disjoint from the
/// edit at offset 0 so reuse is actually attempted.
test "incremental: wrapping beyond max depth reports nesting limit (#1084)" {
  let source_id = @diagnostic.SourceId("json-incremental-wrap-max-depth")
  let parser = @loom.Parser(
    " " + nested_array_source(400, "1"),
    @json.json_language,
    source_id~,
  )
  let open_200 = "[".repeat(200)
  let close_200 = "]".repeat(200)
  for _ in 0..<4 {
    let cur = parser.snapshot().source
    let inc1 = parser.apply_changes(
      @text_change.ChangeSet::replace(
        old_length=cur.length(),
        start=0,
        end=0,
        text=open_200,
      ),
    )
    let full1 = @json.json_language.parse_once(inc1.source, source_id~)
    assert_eq(inc1.syntax, full1.syntax)
    assert_eq(inc1.diagnostics, full1.diagnostics)
    assert_true(
      inc1.diagnostics
      .items()
      .iter()
      .any(d => d.message == "Maximum JSON nesting depth exceeded"),
    )

    let cur2 = inc1.source
    let inc2 = parser.apply_changes(
      @text_change.ChangeSet::replace(
        old_length=cur2.length(),
        start=cur2.length(),
        end=cur2.length(),
        text=close_200,
      ),
    )
    let full2 = @json.json_language.parse_once(inc2.source, source_id~)
    assert_eq(inc2.syntax, full2.syntax)
    assert_eq(inc2.diagnostics, full2.diagnostics)
  }
}

///|
/// Regression for #1084: wrapping below the limit still reuses the inner array.
test "incremental: wrapping below max depth reuses inner array (#1084)" {
  let source_id = @diagnostic.SourceId("json-incremental-wrap-below-limit")
  let source = " " + nested_array_source(100, "1")
  let changes = @text_change.ChangeSet::replace(
    old_length=source.length(),
    start=0,
    end=0,
    text="[",
  )
  let reused = @testing.assert_changes_match_full_parse(
    source,
    changes,
    @json.json_language,
    source_id~,
  )
  inspect(reused > 0, content="true")
}

///|
fn nested_object_source(depth : Int32, leaf : String) -> String {
  let builder = StringBuilder()
  for _i = 0; _i < depth; _i = _i + 1 {
    builder.write_string("{\"a\":")
  }
  builder.write_string(leaf)
  for _i = 0; _i < depth; _i = _i + 1 {
    builder.write_char('}')
  }
  builder.to_string()
}

///|
/// Each JSON object opens both `ObjectNode` and `MemberNode`, so `max_depth=512`
/// admits 256 nested objects (512 open nodes) and diagnoses at 257.
test "JSON object nesting boundary: 256 objects succeed and 257 exceed max_depth=512" {
  let ok = @json.json_language.parse_once(nested_object_source(256, "1"))
  assert_eq(ok.diagnostics.length(), 0)

  let too_deep = @json.json_language.parse_once(nested_object_source(257, "1"))
  assert_true(
    too_deep.diagnostics
    .items()
    .iter()
    .any(d => d.message == "Maximum JSON nesting depth exceeded"),
  )
}

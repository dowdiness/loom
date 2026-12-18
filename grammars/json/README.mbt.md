# JSON Parser Example

Lossless CST + incremental JSON parser built on `dowdiness/loom` (MoonBit 1.0 API).

## Quick Start

```mbt check
///|
test "parse json" {
  let source_id = @diagnostic.SourceId("readme.json")
  let value = try! @json.parse(source_id, "{\"hello\": [1, true, null]}")
  inspect(
    value,
    content=(
      #|Object(
      #|  <ReadOnlyArray:
      #|    [("hello", Array(<ReadOnlyArray: [Number(1), Bool(true), Null]>))]>,
      #|)
    ),
  )
}
```

## Incremental Editing

```mbt check
///|
test "incremental json edit" {
  let source_id = @diagnostic.SourceId("readme-edit.json")
  let source = "{\"count\": 1}"
  let parser = @loom.Parser(source, @json.json_language, source_id~)
  let changes = try! @text_change.ChangeSet(source_length=source.length(), changes=[
    @text_change.ReplaceRange(start=10, delete_len=1, inserted="2"),
  ])
  let snap = try! parser.apply_changes(changes)
  inspect(
    @json.syntax_node_to_json(snap.syntax),
    content=(
      #|Object(<ReadOnlyArray: [("count", Number(2))]>)
    ),
  )
}
```

# `dowdiness/markdown`

`dowdiness/markdown` is a CommonMark 0.31.2 parser built on [`dowdiness/loom`](../../core/loom/). Use `parse` for one-shot strings or `IncrementalParser` for live edits; both return the same detached `Document`.

Unlike CommonMark, nesting is limited, so that a hostile document cannot overflow the call stack. A quote, list, emphasis or link opens only where fewer than 256 syntax nodes are open: at most 256 nested quotes or 128 nested lists. The markers of anything deeper are read as text, and the parser reports a diagnostic.

## Quick Start

```mbt check
///|
test "quick start: parse and render HTML" {
  let doc = @markdown.parse("# Hello\n\nA *quick* check.\n")
  assert_eq(doc.html(), "<h1>Hello</h1>\n<p>A <em>quick</em> check.</p>\n")
  assert_eq(doc.diagnostics().is_empty(), true)
}
```

`doc.html()` escapes raw HTML by default. Pass `source_id?` when combining diagnostics across files, or `extensions?` (`Extensions`) to enable optional syntax like task lists.

## Incremental Editing

Create an `IncrementalParser` and push edits with `apply_changes(changes)` (or `replace_source(source)` for a full replacement):

```mbt check
///|
test "incremental parser: apply_changes and read snapshot" {
  let parser = @markdown.IncrementalParser("# Title\n\nBody.\n")
  assert_eq(parser.snapshot().html(), "<h1>Title</h1>\n<p>Body.</p>\n")
  let changes = @text_change.ChangeSet::insert(old_length=15, at=0, text="#")
  parser.apply_changes(changes)
  assert_eq(parser.snapshot().html(), "<h2>Title</h2>\n<p>Body.</p>\n")
}
```

`apply_changes` validates the `@text_change.ChangeSet` against the current source (raising `@loom.SourceMismatch` without mutating state on mismatch) and reuses unchanged CST subtrees and top-level blocks.

## Inspecting and Rewriting a `Document`

A `Document` owns its source text, semantic root (`Node`), and `@loom.DiagnosticSet`, with no live reference to a parser:

- `doc.root() -> Node`, `node.view() -> View`, `node.children() -> ReadOnlyArray[Node]`
- `doc.source_span(node) -> @diagnostic.SourceSpan?` — exact UTF-16 span
- `doc.html_checked(policy)` — render with an explicit `RawHtmlPolicy`
- `doc.canonical_format()` — canonically format and round-trip verify the document
- `doc.to_mdast_json()` — export mdast-compatible `@json.Json`

To inspect (`text()`, `span()`) or edit one span without reformatting surrounding text, ask for a `Selection` (`WholeNode`, `Content`, `Destination`, `Title`, or `AutolinkDisplay`):

```mbt check
///|
test "selection: inspect and rewrite link destination without touching surrounding text" {
  let doc = @markdown.parse("See [docs](https://example.com/old)   later.\n")
  let para = doc.root().children()[0]
  let link = para.children()[1]
  match doc.selection(link, @markdown.SelectionKind::Destination) {
    Some(sel) => {
      assert_eq(sel.text(), "https://example.com/old")
      assert_eq(
        sel.rewrite("https://example.com/new"),
        "See [docs](https://example.com/new)   later.\n",
      )
    }
    None => abort("expected destination selection")
  }
}
```

## Advanced: Live Previews, CST, and Role Spans

### Top-Level Block Reuse (`DocumentUpdate`)

Live preview renderers can skip unchanged blocks via `IncrementalParser::latest_update()` (or `@markdown.DocumentUpdates().update(snapshot)`):

1. Save `let prev = update.as_previous()` after rendering.
2. On the next revision, call `next_update.top_level_blocks(previous=prev)`.
3. Each `TopLevelBlock` exposes `{ node, matched_previous_block_index : Int32? }`.

A match index is returned only when the previous update came directly from the same producer, neither revision has diagnostics or reference-definition changes, and the block matches unambiguously one-to-one.

### Direct `@loom` Integration

Use `@cst.language` (`dowdiness/markdown/cst`) with `@loom.Parser` directly:

```mbt check
///|
test "grammar integration: direct parser" {
  let source_id = @diagnostic.SourceId("markdown-readme-parser")
  let parser = @loom.Parser("# Hello\n", @cst.language, source_id~)
  let snapshot = parser.replace_source("## World\n")
  let doc = @markdown.DocumentUpdates().update(snapshot).document()
  assert_eq(doc.html(), "<h2>World</h2>\n")
}
```

### Editor Role Spans (`dowdiness/markdown/roles`)

`@roles.project` maps `@seam.SyntaxNode` to syntax-highlighting spans (and can be attached to `@loom_reactive.Parser::view(@roles.project)` for live reactive updates):

```mbt check
///|
test "editor role spans: projection and export JSON" {
  let source_id = @diagnostic.SourceId("markdown-readme-role-spans")
  let snapshot = @cst.language.parse_once("[text](page_(C).html)\n", source_id~)
  let spans = @roles.project(snapshot.syntax)
  inspect(spans.length() > 0, content="true")
  inspect(spans[0].role() == Punctuation, content="true")
  inspect(
    @roles.export_json(spans).stringify().contains("\"role\""),
    content="true",
  )
}
```

## Running Tests

```bash
cd grammars/markdown
moon test
moon bench --release
```

Full signatures: [`pkg.generated.mbti`](pkg.generated.mbti).

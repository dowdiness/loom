# `dowdiness/markdown`

In Markdown, `*` can start emphasis, a list item, or literal text depending on surrounding lines and reference definitions anywhere in the file. `dowdiness/markdown` implements CommonMark 0.31.2 on [`dowdiness/loom`](../../core/loom/) using `@loom.StatefulLexer::chunked`. Both batch and incremental parsing produce the same detached `Document`.

## Quick Start

```mbt check
///|
test "quick start: parse and render HTML" {
  let doc = @markdown.parse("# Hello\n\nA *quick* check.\n")
  assert_eq(doc.html(), "<h1>Hello</h1>\n<p>A <em>quick</em> check.</p>\n")
  assert_eq(doc.diagnostics().is_empty(), true)
}
```

`parse` defaults to `@diagnostic.SourceId("markdown")`. Pass `source_id?` when combining diagnostics across files, and `extensions?` (`Extensions`) to enable optional syntax like task lists.

## `Document` and `Node`

A `Document` owns its source text, semantic root (`Node`), and `@loom.DiagnosticSet`, and implements `@diagnostic.SourceResolver`. It holds no live reference to a parser.

- `doc.root() -> Node` — top-level semantic node.
- `node.view() -> View` — exhaustive semantic variants (headings, paragraphs, lists with marker/spread/task info, code blocks, links, autolinks, emphasis, raw HTML, recovered nodes).
- `node.children() -> ReadOnlyArray[Node]` — zero-allocation direct children.
- `node.origin() -> Origin` and `doc.source_span(node) -> @diagnostic.SourceSpan?` — exact UTF-16 source spans.
- `doc.html()` — renders HTML with raw HTML escaped; `doc.html_checked(policy)` takes an explicit `RawHtmlPolicy`.
- `doc.to_mdast_json()` — exports an mdast-compatible `@json.Json` tree.

### Source-Preserving Local Rewrites

Re-formatting a whole document from an AST often alters unrelated spacing or link styles. Use `Document::selection` to rewrite one span in place:

```mbt check
///|
test "selection: rewrite link destination without touching surrounding text" {
  let doc = @markdown.parse("See [docs](https://example.com/old)   later.\n")
  let para = doc.root().children()[0]
  let link = para.children()[1]
  match doc.selection(link, @markdown.SelectionKind::Destination) {
    Some(sel) =>
      assert_eq(
        sel.rewrite("https://example.com/new"),
        "See [docs](https://example.com/new)   later.\n",
      )
    None => abort("expected destination selection")
  }
}
```

`SelectionKind` supports `WholeNode`, `Content`, `Destination`, `Title`, and `AutolinkDisplay`.

## Incremental Editing

Create an `IncrementalParser` and push edits through `update(source, changes?)`:

```mbt check
///|
test "incremental parser: update and read snapshot" {
  let parser = @markdown.IncrementalParser("# Title\n\nBody.\n")
  assert_eq(parser.snapshot().html(), "<h1>Title</h1>\n<p>Body.</p>\n")
  parser.update("## Title\n\nBody.\n")
  assert_eq(parser.snapshot().html(), "<h2>Title</h2>\n<p>Body.</p>\n")
}
```

`source` is always authoritative. Passing an optional `@text_change.ChangeSet` enables CST subtree reuse; a mismatched change set raises `UpdateError::ChangeSetMismatch` without mutating state.

### Top-Level Block Reuse (`DocumentUpdate`)

To keep unchanged DOM nodes or layout blocks in a live preview, read `IncrementalParser::latest_update()` (or `@markdown.DocumentUpdates(reactive_parser)`):

1. Save `let prev = update.as_previous()` after rendering.
2. On the next revision, call `next_update.top_level_blocks(previous=prev)`.
3. Each `TopLevelBlock` carries `{ node, matched_previous_block_index : Int32? }`.

A match index is returned only when the previous update came directly from the same producer, neither revision has diagnostics or reference-definition changes, and the block matches unambiguously one-to-one. Every other case returns `None`.

## Subpackages and Low-Level Integration

| Package | Role |
|---------|------|
| `dowdiness/markdown/token` | Token enum and list-marker types |
| `dowdiness/markdown/syntax` | CST `SyntaxKind` enum |
| `dowdiness/markdown/cst` | `@cst.language` (`@loom.Language[Token, SyntaxKind]`) |
| `dowdiness/markdown/ir` | Semantic IR (`Node`, `View`, `Origin`, HTML/mdast lowering) |
| `dowdiness/markdown/roles` | Syntax-highlighting role spans over `@seam.SyntaxNode` |

You can drive `@cst.language` directly with `@loom.Parser` or `@reactive.ReactiveParser`:

```mbt check
///|
test "grammar integration: reactive parser" {
  let source_id = @diagnostic.SourceId("markdown-readme-reactive")
  let parser = @reactive.ReactiveParser(source_id, "# Hello\n", @cst.language)
  parser.replace_source("## World\n")
  let doc = @markdown.DocumentUpdates(parser).document_update().document()
  assert_eq(doc.html(), "<h2>World</h2>\n")
}
```

### Editor Role Spans (`dowdiness/markdown/roles`)

`@roles.project` maps a `@seam.SyntaxNode` to typed role spans (`role()`, `start()`, `end()`), and `@roles.attach(parser)` maintains them reactively:

```mbt check
///|
test "editor role spans: attach and export JSON" {
  let source_id = @diagnostic.SourceId("markdown-readme-role-spans")
  let parser = @reactive.ReactiveParser(
    source_id, "[text](page_(C).html)\n", @cst.language,
  )
  let attachment = @roles.attach(parser)
  let spans = attachment.spans()
  inspect(spans.length() > 0, content="true")
  inspect(spans[0].role() == Punctuation, content="true")
  inspect(
    @roles.export_json(spans).stringify().contains("\"role\""),
    content="true",
  )
  attachment.dispose()
}
```

## Running Tests

```bash
cd grammars/markdown
moon test
moon bench --release
```

Full signatures: [`pkg.generated.mbti`](pkg.generated.mbti).

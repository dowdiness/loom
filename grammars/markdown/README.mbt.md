# `dowdiness/markdown`

Markdown is harder to parse incrementally than most programming languages. Whether `*` starts emphasis, a list item, or literal text depends on surrounding lines, delimiter runs, and link reference definitions that may appear at the bottom of the file. A naive parser either re-reads the whole document on every keystroke or drops source spans needed by editors.

`dowdiness/markdown` builds a CommonMark 0.31.2 parser on [`dowdiness/loom`](../../core/loom/) using `@loom.StatefulLexer::chunked` for line-start, inline, and fenced-code modes. Batch parsing and incremental parsing converge on the same detached, source-bound `Document` type.

## Quick Start

For one-shot parsing, call `parse(source)` and read HTML, diagnostics, or the semantic tree directly from the returned `Document`:

```mbt check
///|
test "quick start: parse and render HTML" {
  let doc = @markdown.parse("# Hello\n\nA *quick* check.\n")
  assert_eq(doc.html(), "<h1>Hello</h1>\n<p>A <em>quick</em> check.</p>\n")
  assert_eq(doc.diagnostics().is_empty(), true)
}
```

`parse` defaults to `@diagnostic.SourceId("markdown")`. Pass an explicit `source_id?` when aggregating diagnostics across multiple files, and `extensions?` (`Extensions`) to enable optional syntax such as task lists.

## `Document` and `Node`

A `Document` owns its source text, semantic root (`Node`), and `@loom.DiagnosticSet`, and implements `@diagnostic.SourceResolver`. Once created, it has no live reference to a parser or reactive runtime.

Inspecting a `Document`:

- `doc.root() -> Node` returns the top-level semantic node.
- `node.view() -> View` exposes every semantic variant exhaustively (headings, paragraphs, lists with marker/spread/task metadata, code blocks, links with reference form, autolinks, emphasis, raw HTML, and recovered nodes).
- `node.children() -> ReadOnlyArray[Node]` returns direct child nodes without allocating a wrapper array.
- `node.origin() -> Origin` and `doc.source_span(node) -> @diagnostic.SourceSpan?` map a node back to its exact UTF-16 source span.
- `doc.html()` renders HTML with raw HTML escaped by default; `doc.html_checked(policy)` applies an explicit `RawHtmlPolicy` (`Escape`, `PassThrough`, or `Reject`).
- `doc.to_mdast_json()` exports an mdast-compatible `@json.Json` tree.

### Source-Preserving Local Rewrites

Formatting an entire Markdown file from an AST often normalizes unrelated whitespace, list markers, or link syntax. When an editor only needs to replace a single heading's text or a link's destination, ask the `Document` for a `Selection`:

```mbt check
///|
test "selection: rewrite link destination without touching surrounding text" {
  let doc = @markdown.parse("See [docs](https://example.com/old)   later.\n")
  let para = doc.root().children()[0]
  let link = para.children()[1]
  match doc.selection(link, @markdown.SelectionKind::Destination) {
    Some(sel) => assert_eq(sel.rewrite("https://example.com/new"), "See [docs](https://example.com/new)   later.\n")
    None => abort("expected destination selection")
  }
}
```

`SelectionKind` supports `WholeNode`, `Content`, `Destination`, `Title`, and `AutolinkDisplay`. `doc.preserve_rewrite()` validates full-document lossless reconstruction.

## Incremental Editing

When a document changes repeatedly, create an `IncrementalParser` and push edits through `update(source, changes?)`:

```mbt check
///|
test "incremental parser: update and read snapshot" {
  let parser = @markdown.IncrementalParser("# Title\n\nBody.\n")
  assert_eq(parser.snapshot().html(), "<h1>Title</h1>\n<p>Body.</p>\n")
  parser.update("## Title\n\nBody.\n")
  assert_eq(parser.snapshot().html(), "<h2>Title</h2>\n<p>Body.</p>\n")
}
```

`update` treats the new `source` string as authoritative. Supplying an optional `@text_change.ChangeSet` lets the underlying parser reuse unchanged CST subtrees; if the `ChangeSet` does not match the transition from old source to new source, `update` raises `UpdateError::ChangeSetMismatch` without mutating parser state.

### Top-Level Block Reuse Evidence (`DocumentUpdate`)

A live preview renderer often wants to know which top-level blocks did not change so it can keep existing DOM nodes or layout caches intact. `IncrementalParser::latest_update()` (or `@markdown.DocumentUpdates(reactive_parser)` when integrating directly with `@reactive.ReactiveParser`) returns a `DocumentUpdate`:

- Save `let prev = update.as_previous()` after rendering an accepted revision.
- On the next revision, call `next_update.top_level_blocks(previous=prev)`.
- Each `TopLevelBlock` carries `{ node, matched_previous_block_index : Int32? }`.

A positive `matched_previous_block_index` is emitted only when the previous update came directly from the same producer, neither revision has diagnostics or reference-definition changes that could alter inline links elsewhere, and the block's semantic content matches unambiguously one-to-one. In every other case it returns `None`, failing closed so renderers never reuse stale output.

## Working with the Underlying CST and Language

`dowdiness/markdown` layers cleanly over three subpackages:

| Package | Role |
|---------|------|
| `dowdiness/markdown/token` | Token enum and list-marker types (`OrderedListMarker`, `UnorderedListMarker`) |
| `dowdiness/markdown/syntax` | CST `SyntaxKind` enum and raw-kind mappings |
| `dowdiness/markdown/cst` | `@cst.language` (`@loom.Language[Token, SyntaxKind]`) |
| `dowdiness/markdown/ir` | Semantic IR (`Node`, `View`, `Origin`, `Extensions`, HTML/mdast lowering) |
| `dowdiness/markdown/roles` | Syntax-highlighting role spans projected from `@seam.SyntaxNode` |

You can drive `@cst.language` directly through `@loom.Parser` or `@reactive.ReactiveParser`:

```mbt check
///|
test "grammar integration: imperative and reactive parsers" {
  let source_id = @diagnostic.SourceId("markdown-readme-reactive")
  let parser = @reactive.ReactiveParser(source_id, "# Hello\n", @cst.language)
  parser.replace_source("## World\n")
  let doc = @markdown.DocumentUpdates(parser).document_update().document()
  assert_eq(doc.html(), "<h2>World</h2>\n")
}
```

### Editor Role Spans (`dowdiness/markdown/roles`)

For syntax highlighting over the live recovered CST, `@roles.project` maps a `@seam.SyntaxNode` to typed role spans (`role()`, `start()`, `end()`), and `@roles.attach(parser)` maintains that projection reactively on the parser's runtime:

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

Full public signatures: [`pkg.generated.mbti`](pkg.generated.mbti).

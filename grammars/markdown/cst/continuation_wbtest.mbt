///|
fn run_with_continuation_context(
  source_id : @diagnostic.SourceId,
  source : String,
  f : (@loom.SyntaxContext[@token.Token, @syntax.SyntaxKind]) -> Unit,
) -> Unit {
  let lang = @loom.Language(lexer=@lexer.new(), parse=f)
  ignore(lang.parse_once(source, source_id~))
}

///|
/// Advance to the first Newline softbreak. A source that begins with `\n`
/// tokenizes that leading break as BlankLine, which is not the observation
/// point used by the inline continuation driver.
fn seek_continuation_newline(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  while !(ctx.peek() is Newline) && ctx.peek() != EOF {
    match ctx.peek() {
      BlankLine => ctx.bump(@syntax.BlankLineToken)
      Text(_) => ctx.bump(@syntax.TextToken)
      Indentation(_) => ctx.bump(@syntax.IndentationToken)
      _ => abort("continuation fixture could not reach newline")
    }
  }
  guard ctx.peek() is Newline else {
    abort("continuation fixture source lacks a newline softbreak")
  }
}

///|
/// The rule's answer for a paragraph that `item` or a quote may own: `None`
/// when the paragraph ends, else whether the next line carries quote markers.
priv struct ContinuationCase {
  quoted : Bool
  item : ItemIndents?
  /// Ask as a Setext candidate, whose text also ends at its underline.
  setext : Bool
}

///|
fn ContinuationCase::ContinuationCase(
  quoted~ : Bool = false,
  item? : Int32,
  setext~ : Bool = false,
) -> ContinuationCase {
  { quoted, item: item.map(item_indents), setext, }
}

///|
fn ContinuationCase::decide(self : ContinuationCase, ctx : Ctx) -> String {
  let quote = if self.quoted {
    Some(BlockQuoteLineContext(Root, 1))
  } else {
    None
  }
  let line = if self.setext {
    SetextCandidate::{ quote, item: self.item, prefixed: false, }.decide_line(
      ctx,
    )
  } else {
    decide_paragraph_continuation(ctx, quote, self.item)
  }
  match line {
    None => "stop"
    Some(LineContinuation(None)) => "text"
    Some(LineContinuation(Some(_))) => "marked text"
  }
}

///|
/// Ask at the first line break of `source`, or at its start, and check that
/// asking consumes nothing.
fn assert_continuation(
  case : ContinuationCase,
  source : String,
  expected : String,
  at_start~ : Bool = false,
) -> Unit raise {
  let source_id = @diagnostic.SourceId("markdown-continuation")
  let mut actual = ""
  let mut pure = false
  run_with_continuation_context(source_id, source, fn(ctx) {
    if !at_start {
      seek_continuation_newline(ctx)
    }
    let before = ctx.current_range()
    actual = case.decide(ctx)
    pure = ctx.current_range() == before
  })
  assert_eq((source, actual, pure), (source, expected, true))
}

///|
test "continuation: root paragraph" {
  for
    case in [
      ("para\nbar\n", "text"),
      // Four columns cannot open a block.
      ("para\n    ---\n", "text"),
      ("para\n    - bar\n", "text"),
      // A lone marker, a start other than 1 and type 7 HTML do not interrupt.
      ("para\n-\n", "text"),
      ("para\n2. x\n", "text"),
      ("Foo\n<a href=\"bar\">\nbaz\n", "text"),
      ("Foo\n <a href=\"bar\">\nbaz\n", "text"),
      ("para\n\n", "stop"),
      ("para\n---\n", "stop"),
      ("para\n- item\n", "stop"),
      ("para\n1. x\n", "stop"),
      ("para\n</td>\n", "stop"),
    ] {
    assert_continuation(ContinuationCase(), case.0, case.1)
  }
}

///|
test "continuation: list item paragraph" {
  for
    case in [
      ("para\nchild\n", "text"),
      ("para\n  child\n", "text"),
      // The start-1 rule protects the paragraph's own container only: outside
      // the item no paragraph is open, so any number opens a list.
      ("para\n  2. child\n", "text"),
      ("para\n2. child\n", "stop"),
      ("para\n# heading\n", "stop"),
    ] {
    assert_continuation(ContinuationCase(item=2), case.0, case.1)
    assert_continuation(ContinuationCase(item=2, setext=true), case.0, case.1)
  }
}

///|
test "continuation: block quote paragraph" {
  for
    case in [
      ("para\n> bar\n", "marked text"),
      ("para\n>     ---\n", "marked text"),
      ("para\n>2. x\n", "marked text"),
      // Four columns before `>` make it text, not a marker.
      ("para\n    > bar\n", "text"),
      ("para\nbar\n", "text"),
      ("para\n    ---\n", "text"),
      // CommonMark 238.
      ("para\n    - bar\n", "text"),
      // An unquoted marker belongs to the outer container.
      ("para\n2. x\n", "stop"),
      ("para\n  2. x\n", "stop"),
      ("para\n  - x\n", "stop"),
      ("para\n---\n", "stop"),
      ("para\n- item\n", "stop"),
    ] {
    assert_continuation(ContinuationCase(quoted=true), case.0, case.1)
  }
}

///|
test "continuation: a Setext heading's text ends at its underline" {
  let root = ContinuationCase(setext=true)
  let quoted = ContinuationCase(quoted=true, setext=true)
  assert_continuation(root, "para\nbar\n", "text")
  assert_continuation(root, "para\n2. x\n", "text")
  assert_continuation(root, "para\n===\n", "stop")
  assert_continuation(root, "para\n---\n", "stop")
  assert_continuation(root, "para\n1. x\n", "stop")
  assert_continuation(quoted, "para\n> bar\n", "marked text")
  assert_continuation(quoted, "para\n>2. x\n", "marked text")
  assert_continuation(quoted, "para\n> ===\n", "stop")
  assert_continuation(quoted, "para\n> ---\n", "stop")
  let item = ContinuationCase(item=0, setext=true)
  assert_continuation(item, "para\n===\n", "stop")
  assert_continuation(root, "bar\n", "stop", at_start=true)
  assert_continuation(quoted, "bar\n", "stop", at_start=true)
}

///|
fn assert_root_setext_candidate_is_complete(
  source : String,
  prefixed : Bool,
) -> Unit {
  let source_id = @diagnostic.SourceId("markdown-root-setext-candidate-parity")
  let mut candidate = false
  let mut parsed = false
  run_with_continuation_context(source_id, source, fn(ctx) {
    candidate = SetextCandidate::{ quote: None, item: None, prefixed, }.is_plausible(
      ctx,
    )
  })
  run_with_continuation_context(source_id, source, fn(ctx) {
    parsed = SetextCandidate::{ quote: None, item: None, prefixed, }.try_parse(
      ctx,
    )
  })
  guard !parsed || candidate else {
    abort("root Setext candidate scan rejected a valid heading")
  }
}

///|
fn item_indents(content : Int32) -> ItemIndents {
  { content, enclosing: None, }
}

///|
fn run_with_list_item_setext_body_context(
  source_id : @diagnostic.SourceId,
  source : String,
  f : (@loom.SyntaxContext[@token.Token, @syntax.SyntaxKind], ItemIndents) -> Unit,
) -> Unit {
  run_with_continuation_context(source_id, source, fn(ctx) {
    let marker_start_column = current_token_leading_indent(ctx)
    consume_line_prefix(ctx, ctx.peek() is Indentation(_))
    let content_indent = current_list_item_content_indent(
      ctx, marker_start_column,
    )
    ctx.bump(@syntax.ListMarkerToken)
    f(ctx, item_indents(content_indent))
  })
}

///|
fn assert_list_item_setext_candidate_is_complete(source : String) -> Unit {
  let source_id = @diagnostic.SourceId("markdown-list-setext-candidate-parity")
  let mut candidate = false
  let mut parsed = false
  run_with_list_item_setext_body_context(source_id, source, fn(ctx, indent) {
    candidate = SetextCandidate::{
      quote: None,
      item: Some(indent),
      prefixed: false,
    }.is_plausible(ctx)
  })
  run_with_list_item_setext_body_context(source_id, source, fn(ctx, indent) {
    parsed = SetextCandidate::{
      quote: None,
      item: Some(indent),
      prefixed: false,
    }.try_parse(ctx)
  })
  guard !parsed || candidate else {
    abort("list-item Setext candidate scan rejected a valid heading")
  }
}

///|
test "Setext candidate scan admits every full-parser success" {
  for
    case in [
      ("Title\n---\n", false),
      ("Foo *bar\nbaz*\n====\n", false),
      ("`Foo\n----\n`\n", false),
      ("  Indented\n  ===\n", true),
      ("Foo\n2. continuation\n---\n", false),
    ] {
    let (source, prefixed) = case
    assert_root_setext_candidate_is_complete(source, prefixed)
  }
  for
    source in [
      "- Listed\n  ---\n", "- Foo *bar\n  baz*\n  ===\n", "- x `a\n  b`\n  ---\n",
    ] {
    assert_list_item_setext_candidate_is_complete(source)
  }
}

///|
test "applying a continuation rolls back with lookahead" {
  let source_id = @diagnostic.SourceId("markdown-continuation-rollback")
  let mut restored = false
  run_with_continuation_context(source_id, "para\nchild\n", fn(ctx) {
    seek_continuation_newline(ctx)
    let before = ctx.current_range()
    ctx.lookahead(() => {
      guard decide_paragraph_continuation(ctx, None, None) is Some(line) else {
        abort("expected paragraph continuation")
      }
      line.apply(ctx)
    })
    restored = ctx.current_range() == before
  })
  assert_true(restored)
}

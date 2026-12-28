// Chunked Markdown lexer regression tests and 1024-line fence benchmark.

///|
fn session_test_source(line_count : Int32, indent : String) -> String {
  let out = StringBuilder()
  out.write_string("- item\n")
  out.write_string(indent + "```\n")
  for i = 0; i < line_count; i = i + 1 {
    out.write_string(indent + "code_" + i.to_string() + "\n")
  }
  out.write_string(indent + "```\n")
  out.to_string()
}

///|
test "quoted fence ownership bands tokenize owned and unowned lines" {
  let opening = "> 10. > ```\n"
  for
    (prefix, owned) in [
      (">     > ", true),
      (">        > ", true),
      ("> \t  > ", true),
      (">\t  > ", true),
      (">    > ", false),
      (">         > ", false),
      ("> \t> ", false),
      ("> ", false),
    ] {
    let source = opening + prefix + "code\n>     > ```\n"
    let tokens = @lexer.tokenize(source)
    let has_code_text = tokens.iter().any(tok => tok.token is CodeText("code"))
    if has_code_text != owned {
      fail(
        "prefix \{@debug.to_string(prefix)}: expected owned=\{owned}, got has_code_text=\{has_code_text}",
      )
    }
  }
}

///|
test "interleaved incremental parsers stay independent across edits" {
  let source_id_a = @diagnostic.SourceId("markdown-session-a")
  let source_id_b = @diagnostic.SourceId("markdown-session-b")
  let source_a = session_test_source(16, "  ")
  let source_b = session_test_source(16, "    ")
  let parser_a = @loom.Parser(source_a, @cst.language, source_id=source_id_a)
  let parser_b = @loom.Parser(source_b, @cst.language, source_id=source_id_b)
  let code_a = source_a.find("code_8").unwrap()
  let code_b = source_b.find("code_8").unwrap()
  let inserted = "x_"
  let edited_a = source_a[:code_a].to_owned() +
    inserted +
    source_a[code_a:].to_owned()
  let edited_b = source_b[:code_b].to_owned() +
    inserted +
    source_b[code_b:].to_owned()
  apply_test_edit(
    parser_a,
    TestEdit::insert(code_a, inserted.length()),
    edited_a,
  )
  apply_test_edit(
    parser_b,
    TestEdit::insert(code_b, inserted.length()),
    edited_b,
  )
  let fresh_a = @loom.Parser(edited_a, @cst.language, source_id=source_id_a)
  let fresh_b = @loom.Parser(edited_b, @cst.language, source_id=source_id_b)
  assert_eq(parser_a.snapshot().syntax, fresh_a.snapshot().syntax)
  assert_eq(parser_b.snapshot().syntax, fresh_b.snapshot().syntax)
  apply_test_edit(
    parser_a,
    TestEdit::delete(code_a, code_a + inserted.length()),
    source_a,
  )
  apply_test_edit(
    parser_b,
    TestEdit::delete(code_b, code_b + inserted.length()),
    source_b,
  )
  let restored_fresh_a = @loom.Parser(
    source_a,
    @cst.language,
    source_id=source_id_a,
  )
  let restored_fresh_b = @loom.Parser(
    source_b,
    @cst.language,
    source_id=source_id_b,
  )
  assert_eq(parser_a.snapshot().syntax, restored_fresh_a.snapshot().syntax)
  assert_eq(parser_b.snapshot().syntax, restored_fresh_b.snapshot().syntax)
  assert_eq(parser_block_ast(parser_a), parser_block_ast(restored_fresh_a))
  assert_eq(parser_block_ast(parser_b), parser_block_ast(restored_fresh_b))
}

///|
test "integrated session replay: 1024 lines" (b : @bench.T) {
  let source = session_test_source(1024, "  ")
  let source_id = @diagnostic.SourceId("markdown-session-bench")
  let lexer = @lexer.new()
  b.bench(() => b.keep(lexer.lex(source, source_id~).tokens().length()))
}

///|
test "integrated stateless replay control: 1024 lines" (b : @bench.T) {
  let source = session_test_source(1024, "  ")
  let source_id = @diagnostic.SourceId("markdown-stateless-bench")
  b.bench(() => b.keep(@lexer.new().lex(source, source_id~).tokens().length()))
}

///|
test "incremental: production marker delimiter relex matches detached tokenize" {
  let source_id = @diagnostic.SourceId("markdown-incremental-marker-relex")
  let source = "1. one\n2. two\n"
  let new_source = "1. one\n2) two\n"
  let edit : TestEdit = {
    start: "1. one\n2".length(),
    old_len: ".".length(),
    new_len: ")".length(),
  }
  let _ = assert_test_edit_matches_full_parse(
    source_id, "production marker delimiter relex", source, edit, new_source, @cst.language,
  )
}

///|
test "incremental: editing list marker before blank-separated quoted fence matches full parse" {
  let source_id = @diagnostic.SourceId("markdown-incremental-quoted-fence-list")
  let cases : Array[(String, String, TestEdit, String)] = [
    (
      "root ordered list removed before blank lines and 4-space quoted fence",
      "10. item\n\n\n    > ```\n    > code\n    > ```\n",
      { start: 0, old_len: 1, new_len: 1, },
      "x0. item\n\n\n    > ```\n    > code\n    > ```\n",
    ),
    (
      "root ordered list narrowed before blank lines and 4-space quoted fence",
      "10. item\n\n\n    > ```\n    > code\n    > ```\n",
      { start: 1, old_len: 1, new_len: 0, },
      "1. item\n\n\n    > ```\n    > code\n    > ```\n",
    ),
    (
      "quoted ordered list removed before blank quote lines and nested quoted fence",
      "> 10. item\n>\n>\n>     > ```\n>     > code\n>     > ```\n",
      { start: 2, old_len: 1, new_len: 1, },
      "> x0. item\n>\n>\n>     > ```\n>     > code\n>     > ```\n",
    ),
    (
      "root ordered list removed before consecutive quoted fences",
      "10. item\n    > ```\n    > a\n    > ```\n    > ```\n    > b\n    > ```\n",
      { start: 0, old_len: 1, new_len: 1, },
      "x0. item\n    > ```\n    > a\n    > ```\n    > ```\n    > b\n    > ```\n",
    ),
  ]
  for (label, source, edit, new_source) in cases {
    let _ = assert_test_edit_matches_full_parse(
      source_id, label, source, edit, new_source, @cst.language,
    )
  }
}

///|
test "html block ending list ownership before quoted fence" {
  let source_id = @diagnostic.SourceId("markdown-html-block-list-exit")
  // HtmlBlockRaw: unindented line `x` exits the outer list item so the
  // subsequent quoted fence is top-level (not list-owned).
  let html_raw_source =
    #|- a
    #|  <div>
    #|x
    #|
    #|  > ~~~
    #|> *abc*
    #|> ~~~
    #|
  assert_eq(
    parse(html_raw_source, source_id~).html(),
    (
      #|<ul>
      #|<li>a
      #|&lt;div&gt;
      #|</li>
      #|</ul>
      #|<p>x</p>
      #|<blockquote>
      #|<pre><code>*abc*
      #|</code></pre>
      #|</blockquote>
      #|
    ),
  )
  // Incremental parity: indenting `x` to `  x` keeps the list item open across
  // the HTML block and changes ownership of `  > ~~~`.
  let html_raw_indented =
    #|- a
    #|  <div>
    #|  x
    #|
    #|  > ~~~
    #|> *abc*
    #|> ~~~
    #|
  let x_pos = html_raw_source.find("x").unwrap()
  let _ = assert_test_edit_matches_full_parse(
    source_id,
    "indenting line inside HtmlBlockRaw restores list ownership",
    html_raw_source,
    TestEdit::insert(x_pos, 2),
    html_raw_indented,
    @cst.language,
  )
  // HtmlBlockUntil: unindented `x` inside `<!-- ... -->` drops outer list
  // ownership even when the closing delimiter line `  -->` is indented.
  let html_until_source =
    #|- a
    #|  <!--
    #|x
    #|  -->
    #|
    #|  > ~~~
    #|> *abc*
    #|> ~~~
    #|
  let until_tokens = @lexer.tokenize(html_until_source)
  assert_true(until_tokens.iter().any(tok => tok.token is CodeText("*abc*")))
  // CodeBlock: unindented `x` inside a fenced code block also drops outer list
  // ownership even when the closing fence line is indented.
  let code_block_source =
    #|- a
    #|  ```
    #|x
    #|  ```
    #|
    #|  > ~~~
    #|> *abc*
    #|> ~~~
    #|
  let code_tokens = @lexer.tokenize(code_block_source)
  assert_true(code_tokens.iter().any(tok => tok.token is CodeText("*abc*")))
}

///|
test "empty list item followed by blank line does not own subsequent quoted fence" {
  let source_id = @diagnostic.SourceId("markdown-empty-list-blank-quoted-fence")
  // Empty list item (`-  \n`) closes on the blank line (CommonMark 5.2),
  // so `  > ~~~` is a top-level blockquote whose fence continues on `> *abc*`.
  let empty_with_spaces = "-  \n\n  > ~~~\n> *abc*\n> ~~~\n"
  assert_eq(
    parse(empty_with_spaces, source_id~).html(),
    (
      #|<ul>
      #|<li></li>
      #|</ul>
      #|<blockquote>
      #|<pre><code>*abc*
      #|</code></pre>
      #|</blockquote>
      #|
    ),
  )
  let empty_bare = "-\n\n  > ~~~\n> *abc*\n> ~~~\n"
  assert_eq(
    parse(empty_bare, source_id~).html(),
    (
      #|<ul>
      #|<li></li>
      #|</ul>
      #|<blockquote>
      #|<pre><code>*abc*
      #|</code></pre>
      #|</blockquote>
      #|
    ),
  )
  // Incremental parity: adding content to the empty list item before the blank
  // line makes it own `  > ~~~`.
  let filled_same_line = "- a\n\n  > ~~~\n> *abc*\n> ~~~\n"
  let _ = assert_test_edit_matches_full_parse(
    source_id,
    "filling empty list item before blank line",
    empty_with_spaces,
    { start: 2, old_len: 1, new_len: 1, },
    filled_same_line,
    @cst.language,
  )
  // Contrast: once an empty list item receives indented content before the
  // blank line, it stays open across the blank line and owns `  > ~~~`.
  let filled_before_blank = "-\n  foo\n\n  > ~~~\n> *abc*\n> ~~~\n"
  assert_eq(
    parse(filled_before_blank, source_id~).html(),
    (
      #|<ul>
      #|<li>
      #|<p>foo</p>
      #|<blockquote>
      #|<pre><code></code></pre>
      #|</blockquote>
      #|</li>
      #|</ul>
      #|<blockquote>
      #|<p><em>abc</em></p>
      #|<pre><code></code></pre>
      #|</blockquote>
      #|
    ),
  )
}

///|
test "list marker followed by single trailing space owns subsequent quoted fence" {
  let source_id = @diagnostic.SourceId("markdown-single-space-list-marker")
  let unordered_single_space = "- \n    > ~~~\n    > *abc*\n    > ~~~\n"
  assert_eq(
    parse(unordered_single_space, source_id~).html(),
    (
      #|<ul>
      #|<li>
      #|<blockquote>
      #|<pre><code>*abc*
      #|</code></pre>
      #|</blockquote>
      #|</li>
      #|</ul>
      #|
    ),
  )
  let ordered_1_single_space = "1. \n    > ~~~\n    > *abc*\n    > ~~~\n"
  assert_eq(
    parse(ordered_1_single_space, source_id~).html(),
    (
      #|<ol>
      #|<li>
      #|<blockquote>
      #|<pre><code>*abc*
      #|</code></pre>
      #|</blockquote>
      #|</li>
      #|</ol>
      #|
    ),
  )
  let ordered_10_single_space = "10. \n    > ~~~\n    > *abc*\n    > ~~~\n"
  assert_eq(
    parse(ordered_10_single_space, source_id~).html(),
    (
      #|<ol start="10">
      #|<li>
      #|<blockquote>
      #|<pre><code>*abc*
      #|</code></pre>
      #|</blockquote>
      #|</li>
      #|</ol>
      #|
    ),
  )
}

///|
test "setext hyphen underline inside list item does not shadow outer list ownership" {
  let source_id = @diagnostic.SourceId("markdown-setext-hyphen-list-ownership")
  let setext_source =
    #|- a
    #|  -
    #|    - a
    #|    > ~~~
    #|  > *abc*
    #|  > ~~~
    #|
  assert_eq(
    parse(setext_source, source_id~).html(),
    (
      #|<ul>
      #|<li>
      #|<h2>a</h2>
      #|<ul>
      #|<li>a</li>
      #|</ul>
      #|<blockquote>
      #|<pre><code>*abc*
      #|</code></pre>
      #|</blockquote>
      #|</li>
      #|</ul>
      #|
    ),
  )
  // Setext underline with trailing space behaves identically.
  let setext_trailing_space = "- a\n  - \n    - a\n    > ~~~\n  > *abc*\n  > ~~~\n"
  assert_eq(
    parse(setext_trailing_space, source_id~).html(),
    parse(setext_source, source_id~).html(),
  )
  // Incremental parity: turning `- a` into `-  ` (empty item) changes `  -`
  // from a Setext underline into a nested empty list item.
  let no_setext_source = "-  \n  -\n    - a\n    > ~~~\n  > *abc*\n  > ~~~\n"
  let _ = assert_test_edit_matches_full_parse(
    source_id,
    "clearing list paragraph text turns following hyphen into nested list",
    setext_source,
    { start: 2, old_len: 1, new_len: 1, },
    no_setext_source,
    @cst.language,
  )
}

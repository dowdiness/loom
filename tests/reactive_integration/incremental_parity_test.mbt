///|
/// Random edits must leave the same tree and diagnostics as a full parse.
///
/// Sources are lists of `fragments`, and each edit inserts, deletes or replaces
/// one of them, so an edit often changes the context of text it does not touch.
/// The seed is fixed: a failure names the source and edit that reproduce it.
fn[T : @loom.TokenKinds, K : @loom.SyntaxKinds] assert_random_edits_match_full_parse(
  language : @loom.Language[T, K],
  fragments : Array[String],
) -> Unit raise {
  let random = @random.Rand::chacha8(seed=b"loom-incremental-parity-seed-001")
  let pick = () => fragments[random.int(limit=fragments.length())]
  let reuse_count = for _ in 0..<4000; total = 0 {
    let parts = Array::makei(random.int(limit=5) + 2, _ => pick())
    let parser = @loom.Parser(parts.join(""), language)
    let reused = for _ in 0..<2; reused = 0 {
      let before = parts.join("")
      let at = random.int(limit=parts.length() + 1)
      let start = parts[:at].join("").length()
      let operation = random.int(limit=3)
      let removed = if operation > 0 && at < parts.length() {
        parts.remove(at)
      } else {
        ""
      }
      let text = if operation != 1 { pick() } else { "" }
      if text != "" {
        parts.insert(at, text)
      }
      let end = start + removed.length()
      let changes = @text_change.ChangeSet::replace(
        old_length=before.length(),
        start~,
        end~,
        text~,
      )
      let incremental = parser.apply_changes(changes)
      let full = language.parse_once(incremental.source)
      guard incremental.syntax == full.syntax &&
        incremental.diagnostics == full.diagnostics else {
        fail(
          "incremental parse diverged: \{before.escape()}, replacing \{start}..\{end} with \{text.escape()}",
        )
      }
      continue reused + incremental.reuse_count
    } nobreak {
      reused
    }
    continue total + reused
  } nobreak {
    total
  }
  // Without reuse the comparison would prove nothing.
  guard reuse_count > 0 else { fail("no edit reused a node") }
}

///|
test "random edits match a full parse: lambda" {
  assert_random_edits_match_full_parse(@lambda.lambda_language, [
    " ", "\n", "let a = ", "{ ", " }", "if x then y else z", "\nw", "(x)", " => ",
    "fn f", " ()", " 1", "(x) => y", " + 1",
  ])
}

///|
test "random edits match a full parse: json" {
  assert_random_edits_match_full_parse(@json.json_language, [
    "[", "]", "{", "}", ",", ", ", "1", " ", "\"a\": ", "{\"a\": 1}", "[1, 2]", "[[1], {\"b\": [2]}]",
    "null",
  ])
}

///|
test "random edits match a full parse: html" {
  assert_random_edits_match_full_parse(@html.html_language, [
    "<b>", "</b>", "<i>", "</i>", "<br>", "x", " ", "<script>s</script>", "<!-- c -->",
    "<", ">", "<b><i>x</i></b>",
  ])
}

///|
test "random edits match a full parse: jsx" {
  assert_random_edits_match_full_parse(@jsx.jsx_language, [
    "<b>", "</b>", "<i ", " a=", "\"s\"", "{x}", "{", "}", "/>", "<>", "</>", "x",
    " ", "<b>x</b>", "<", ">",
  ])
}

///|
test "random edits match a full parse: css" {
  assert_random_edits_match_full_parse(@css-example.css_language, [
    "a", " ", "{ ", " }", ":", ";", "1", "c: 1; ", "b { c: d; }\n", "e { f: 1; g: h; }\n",
    "\n",
  ])
}

///|
test "random edits match a full parse: graph" {
  assert_random_edits_match_full_parse(@graph-dsl.graph_language, [
    "a", " ", "=", "(", ")", ":", ",", "1", "\"s\"", "->", "\n", "a = f(x: 1) -> o\n",
  ])
}

///|
test "random edits match a full parse: moonbit" {
  assert_random_edits_match_full_parse(@moonbit-example.moonbit_language, [
    " ", "\n", "let a = ", "fn f", "(", ")", "(x : Int)", " {", "\n}\n", " b", " + c",
    " * d", "// c\n", "pub(all) ", "struct S {\n}\n", "type T ", "[", "]", ";", "if a ",
  ])
}

///|
test "random edits match a full parse: markdown" {
  assert_random_edits_match_full_parse(@cst.language, [
    "a", " ", "\n", "\n\n", "> ", "- ", "1. ", "*", "**", "_", "`", "[a](b)", "[",
    "]", "# ", "```\n", "    ", "<b>", "---\n", "[a]: b\n", "[a]: b\n\"t", "\"",
    " t\"\n",
  ])
}

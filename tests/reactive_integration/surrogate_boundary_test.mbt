///|
/// Insert each probe at every offset of every sample. No token boundary or
/// diagnostic range may split a surrogate pair, and an incremental insertion
/// must match a full parse.
fn[T, K] assert_probe_lossless_everywhere(
  language : @loom.Language[T, K],
  samples : Array[String],
) -> Unit raise {
  // MoonBit lexes an emoji as an identifier, but U+10000 is illegal there.
  let probes = [
    "😀", "\u{10000}", "\\😀", "😀😀", "\"😀", "\\u1😀", "`😀",
  ]
  for sample in samples {
    for at in 0..<=sample.length() {
      for probe in probes {
        let source = sample[:at].to_owned() + probe + sample[at:].to_owned()
        let full = language.parse_once(source)
        @testing.assert_snapshot_covers_source(full)
        let parser = @loom.Parser(sample, language)
        let inserted = parser.apply_changes(
          @text_change.ChangeSet::insert(
            old_length=sample.length(),
            at~,
            text=probe,
          ),
        )
        guard inserted.syntax == full.syntax &&
          inserted.diagnostics == full.diagnostics else {
          fail("insertion diverged from full parse: \{source.escape()}")
        }
        // Remove one unrelated leading unit while the probe stays in place.
        if at > 0 {
          let removed = parser.apply_changes(
            @text_change.ChangeSet::delete(
              old_length=source.length(),
              start=0,
              end=1,
            ),
          )
          let after = language.parse_once(removed.source)
          @testing.assert_snapshot_covers_source(after)
          guard removed.syntax == after.syntax &&
            removed.diagnostics == after.diagnostics else {
            fail("deletion diverged from full parse: \{source.escape()}")
          }
        }
      }
    }
  }
}

///|
test "no token boundary splits a surrogate pair: jsx" {
  assert_probe_lossless_everywhere(@jsx.jsx_language, [
    "<b c=\"s\" d={e} f='\\n'>x{y \"z\" {w}}</b><></><i/> ",
  ])
}

///|
test "no token boundary splits a surrogate pair: html" {
  assert_probe_lossless_everywhere(@html.html_language, [
    "<!DOCTYPE a><b c=\"s\" d='e' f>x</b><!-- g --><![CDATA[h]]><br/> = \"i\"", "<script a>s</script><style>t</style>",
  ])
}

///|
test "no token boundary splits a surrogate pair: json" {
  assert_probe_lossless_everywhere(@json.json_language, [
    "{\"a\\n\\u12aB\": [1, -2.5e+3, true, false, null]} ",
  ])
}

///|
test "no token boundary splits a surrogate pair: css" {
  assert_probe_lossless_everywhere(@css-example.css_language, [
    "a { b: c 1; }\n",
  ])
}

///|
test "no token boundary splits a surrogate pair: lambda" {
  assert_probe_lossless_everywhere(@lambda.lambda_language, [
    "let a = (x) => y + 1 - 2\nfn f(z) { if w then _ else 3 }\n",
  ])
}

///|
test "no token boundary splits a surrogate pair: graph-dsl" {
  assert_probe_lossless_everywhere(@graph-dsl.graph_language, [
    "a = f(x: 1.5, y: \"s\\t\") -> o\n",
  ])
}

///|
test "no token boundary splits a surrogate pair: moonbit" {
  assert_probe_lossless_everywhere(@moonbit-example.moonbit_language, [
    "fn f(a : Int) -> Int {\n  a + 1 // c\n}\n", "let s = \"t\\{u}\\n\"\nlet c = 'c'\nlet b = b\"d\"\nlet r = re\"e\"\nlet m =\n  #|n\n  $|o\\{p}\n",
  ])
}

///|
test "no token boundary splits a surrogate pair: markdown" {
  assert_probe_lossless_everywhere(@cst.language, [
    "# a *b* **c** `d` [e](f) <g>\n\n> - h\n>   1. i\n---\n", "```js\nk\n```\n<div>\nl\n</div>\n\n[m]: n \"o\"\n\n    p\n",
    "<script>\nq\n</script>\n<!-- r -->\n~~~ s\nt\n~~~\n",
  ])
}

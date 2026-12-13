///|
let lex_property_line_prefixes : Array[String] = [
  "", "", "", "- ", "* ", "+ ", "> ", "1. ", "2) ", "  ", "    ", "\t", "-", "*",
  "> - ", "- * ", "- > ", "- 1. ", "#", "# ", "## ", "```", "~~~", "<div>", "<!-- ",
  "- - ", "_ ", "**", "__", "1.", "-a", "9)", "1234567890. ", "> ```",
]

///|
let lex_property_fragments : Array[String] = [
  "a", "b c", " ", " ", "*", " * ", "-", " - ", "_", "+", "#", ">", "<", "<div>",
  "`", "```", "~~~", "1.", ")", "\\", "[", "]", "(", "x", "\t", "<a>", "-->", "**",
  "=", "\r", "\r\n", "\n", "- ", "* ", "1. ",
]

///|
fn lex_property_below(rs : @quickcheck.RandomState, n : Int32) -> Int32 {
  rs.next_uint(limit=n.reinterpret_as_uint()).reinterpret_as_int()
}

///|
fn lex_property_pick(
  rs : @quickcheck.RandomState,
  xs : Array[String],
) -> String {
  xs[lex_property_below(rs, xs.length())]
}

///|
fn lex_property_fragments_text(
  rs : @quickcheck.RandomState,
  max : Int32,
) -> String {
  let out = StringBuilder()
  for _ in 0..<lex_property_below(rs, max + 1) {
    out.write_string(lex_property_pick(rs, lex_property_fragments))
  }
  out.to_string()
}

///|
#derive(Debug)
priv struct LexEdit {
  start : Int32
  deleted : Int32
  inserted : String
}

///|
fn LexEdit::apply(self : LexEdit, source : String) -> (TestEdit, String) {
  let start = self.start % (source.length() + 1)
  let rest = source.length() - start
  let deleted = if self.deleted < rest { self.deleted } else { rest }
  let next = source[:start].to_owned() +
    self.inserted +
    source[start + deleted:].to_owned()
  (TestEdit::new(start, deleted, self.inserted.length()), next)
}

///|
#derive(Debug)
priv struct LexEditCase {
  source : String
  edits : Array[LexEdit]
}

///|
impl @quickcheck.Arbitrary for LexEditCase with fn arbitrary(size, rs) {
  let source = StringBuilder()
  for _ in 0..<(1 + lex_property_below(rs, size / 8 + 3)) {
    source.write_string(lex_property_pick(rs, lex_property_line_prefixes))
    source.write_string(lex_property_fragments_text(rs, 6))
    if lex_property_below(rs, 6) != 0 {
      source.write_string("\n")
    }
  }
  let edits = Array::makei(1 + lex_property_below(rs, 3), _ => {
    start: lex_property_below(rs, 1 << 20),
    deleted: lex_property_below(rs, 4),
    inserted: lex_property_fragments_text(rs, 2),
  })
  { source: source.to_string(), edits, }
}

///|
impl @quickcheck.Shrink for LexEditCase with fn shrink(self) {
  let out : Array[LexEditCase] = []
  for i in 0..<self.edits.length() {
    if self.edits.length() > 1 {
      let edits = self.edits.copy()
      edits.remove(i) |> ignore
      out.push({ ..self, edits, })
    }
    let edit = self.edits[i]
    for
      smaller in [
        { ..edit, inserted: "", },
        { ..edit, deleted: 0, },
        {
          ..edit,
          inserted: if edit.inserted.is_empty() {
            ""
          } else {
            edit.inserted[1:].to_owned()
          },
        },
      ] {
      if smaller.inserted != edit.inserted || smaller.deleted != edit.deleted {
        let edits = self.edits.copy()
        edits[i] = smaller
        out.push({ ..self, edits, })
      }
    }
  }
  for i in 0..<self.source.length() {
    out.push({
      ..self,
      source: self.source[:i].to_owned() + self.source[i + 1:].to_owned(),
    })
  }
  out.iter()
}

///|
fn lex_property_relex_matches_fresh_lex(case : LexEditCase) -> Bool {
  let source_id = @diagnostic.SourceId("lexer-property")
  let parser = @loom.Parser(source_id, case.source, markdown_language)
  let mut source = case.source
  for edit in case.edits {
    let (edit, next) = edit.apply(source)
    let snap = apply_imperative_test_edit(parser, edit, next)
    let fresh = markdown_language.parse_once(source_id, next)
    if snap.syntax.cst_node() != fresh.syntax.cst_node() {
      return false
    }
    source = next
  }
  true
}

///|
test "lexer property: incremental relex matches a fresh lex" {
  @quickcheck.check(
    lex_property_relex_matches_fresh_lex,
    count=6000,
    max_size=40,
    seed=1,
  )
}

///|
test "lexer property: chunked lexer emits positive contiguous spans covering source" {
  @quickcheck.check(
    (case : LexEditCase) => {
      let source = case.source
      let res = make_markdown_lexer().lex(
        @diagnostic.SourceId("lexer-span"),
        source,
      )
      let tokens = res.tokens()
      let starts = res.starts()
      if tokens.length() != starts.length() {
        return false
      }
      let mut expected = 0
      for i in 0..<tokens.length() {
        if starts[i] != expected || tokens[i].len <= 0 {
          return false
        }
        expected += tokens[i].len
      }
      expected == source.length()
    },
    count=1000,
    max_size=40,
    seed=2,
  )
}

///|
test "lexer property: mid-line edits after prefix read extent match fresh parse" {
  let source_id = @diagnostic.SourceId("lexer-midline-resume")
  for
    (source, target, replacement) in [
      ("> hello *world* foo bar\n", "foo", "baz"),
      ("- - - a *b* c d\n", "c", "xyz"),
      ("# heading *emph* tail\n", "tail", "updated"),
      ("~~strike~~ plain *more* text\n", "more", "changed"),
      ("plain paragraph " + "word ".repeat(200) + "end\n", "end", "fin"),
    ] {
    let parser = @loom.Parser(source_id, source, markdown_language)
    let pos = source.find(target).unwrap()
    let next = source[:pos].to_owned() +
      replacement +
      source[pos + target.length():].to_owned()
    let edit = TestEdit::new(pos, target.length(), replacement.length())
    let snap = apply_imperative_test_edit(parser, edit, next)
    let fresh = markdown_language.parse_once(source_id, next)
    assert_eq(snap.syntax.cst_node(), fresh.syntax.cst_node())
  }
}

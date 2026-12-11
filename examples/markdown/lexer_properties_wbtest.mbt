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
fn lex_property_starts(source : String) -> Array[Int32] {
  make_markdown_lexer()
  .lex(@diagnostic.SourceId("lexer-property"), source)
  .starts()
  .iter()
  .collect()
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
/// The first edit's start, and the start of its line, when the two tokens
/// before the token holding the edit both start after the line's anchor.
fn lex_property_edit_after_anchor(case : LexEditCase) -> (Int32, Int32)? {
  let (edit, _) = case.edits[0].apply(case.source)
  let starts = lex_property_starts(case.source)
  let mut holder = 0
  while holder + 1 < starts.length() && starts[holder + 1] <= edit.start {
    holder += 1
  }
  guard holder >= 2 else { return None }
  let facts = LineFactsCache().facts_at(case.source, starts[holder - 2])
  guard facts.anchor is AnchoredAt(anchor) &&
    starts[holder - 2] > anchor &&
    edit.start <= facts.line_end else {
    return None
  }
  Some((edit.start, facts.line_start))
}

///|
test "lexer property: an edit after a line's anchor preserves incremental parse parity" {
  let source_id = @diagnostic.SourceId("markdown-lex-prop-anchor")
  @quickcheck.check(
    (case : LexEditCase) => {
      let _ = lex_property_edit_after_anchor(case).unwrap()
      let parser = @loom.Parser(source_id, case.source, markdown_language)
      let (edit, next) = case.edits[0].apply(case.source)
      ignore(apply_imperative_test_edit(parser, edit, next))
      let fresh = markdown_language.parse_once(source_id, next)
      parser.snapshot().syntax == fresh.syntax
    },
    filter=case => lex_property_edit_after_anchor(case) is Some(_),
    count=200,
    max_size=40,
    discard_ratio=50,
    seed=2,
  )
}

///|
test "lexer property: line facts are the same from every offset of a line" {
  @quickcheck.check(
    (case : LexEditCase) => {
      let source = case.source
      for pos in 0..<source.length() {
        guard !(source[pos] is ('\n' | '\r')) else { continue }
        let here = LineFactsCache().facts_at(source, pos)
        let next = LineFactsCache().facts_at(source, pos + 1)
        if here.line_start != next.line_start || here.line_end != next.line_end {
          return false
        }
        for at in 0..<=source.length() {
          let here_nested = here.nested_block_start(source, at) is Some(_)
          let next_nested = next.nested_block_start(source, at) is Some(_)
          if here.inline_mode_at(at) != next.inline_mode_at(at) ||
            here_nested != next_nested {
            return false
          }
        }
      }
      true
    },
    count=500,
    max_size=40,
    seed=3,
  )
}

///|
test "lexer property: no nested block starts after a line's anchor" {
  @quickcheck.check(
    (case : LexEditCase) => {
      let source = case.source
      for pos in 0..<=source.length() {
        let facts = LineFactsCache().facts_at(source, pos)
        if facts.inline_mode_at(pos) is InlineAfterLineAnchor &&
          facts.nested_block_start(source, pos) is Some(_) {
          return false
        }
      }
      true
    },
    count=1000,
    max_size=40,
    seed=4,
  )
}

///|
test "lexer property: a shared line facts cache answers like a fresh scan" {
  @quickcheck.check(
    (case : LexEditCase) => {
      let cache = LineFactsCache()
      let mut source = case.source
      for edit in case.edits {
        let (_, next) = edit.apply(source)
        for text in [source, next] {
          for pos in 0..<=text.length() {
            let shared = cache.facts_at(text, pos)
            let fresh = LineFactsCache().facts_at(text, pos)
            if shared.line_start != fresh.line_start ||
              shared.line_end != fresh.line_end ||
              shared.inline_mode_at(pos) != fresh.inline_mode_at(pos) ||
              (shared.nested_block_start(text, pos) is Some(_)) !=
              (fresh.nested_block_start(text, pos) is Some(_)) {
              return false
            }
          }
        }
        source = next
      }
      true
    },
    count=500,
    max_size=40,
    seed=5,
  )
}

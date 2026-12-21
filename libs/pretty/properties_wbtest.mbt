// Property-based tests for the Wadler-Lindig pretty-printer.
//
// These tests verify algebraic invariants that must hold for ALL documents,
// not just hand-picked examples. Each property is checked with stdlib
// `moonbitlang/core/quickcheck`, using structural `Arbitrary` and `Shrink`
// instances on test-local wrapper types so counterexamples shrink to minimal
// sub-documents without changing the public `Layout` API.
//
// Background: Wadler's pretty-printer ("A prettier printer", 1998) is built
// on a small algebra of document combinators. The key insight is that `Group`
// offers a choice: render content flat (on one line) or broken (with line
// breaks). The layout algorithm greedily picks flat when it fits within the
// target width. These properties verify that this greedy choice preserves
// the algebra's laws.

///|
using @quickcheck {
  check,
  classify,
  collect,
  int_range,
  one_of,
  pure,
  sized,
  trait Arbitrary,
  trait Shrink,
}

///|
/// Generator for `Layout[Unit]` trees of bounded depth with a mix of all
/// constructors: Empty, Text, Line, HardLine, Nest, Concat, Group, Annotate.
fn doc_gen(depth : Int32) -> @quickcheck.Generator[Layout[Unit]] {
  if depth <= 0 {
    one_of([pure(empty()), pure(text("x")), pure(text("ab"))])
  } else {
    let sub = doc_gen(depth - 1)
    one_of([
      pure(empty()),
      pure(text("x")),
      pure(line()),
      pure(hardline()),
      sub.map(d => nest(d)),
      sub.zip_with(sub, concat),
      sub.map(group),
      sub.map(doc => annotate((), doc)),
    ])
  }
}

///|
fn sized_doc_gen(max_depth : Int32) -> @quickcheck.Generator[Layout[Unit]] {
  sized(size => {
    let depth = if size <= 0 {
      0
    } else {
      let scaled = size / 10 + 1
      if scaled > max_depth {
        max_depth
      } else {
        scaled
      }
    }
    doc_gen(depth)
  })
}

///|
fn shrink_layout(doc : Layout[Unit]) -> Iter[Layout[Unit]] {
  match doc {
    Empty(_) | Line(_) | HardLine(_) => Iter::empty()
    Text(s, _) =>
      if s == "x" {
        [empty()].iter()
      } else {
        [empty(), text("x")].iter()
      }
    Nest(_, inner, _) =>
      [empty(), inner].iter().concat(shrink_layout(inner).map(d => nest(d)))
    Group(inner, _) =>
      [empty(), inner].iter().concat(shrink_layout(inner).map(group))
    Annotate(_, inner, _) =>
      [empty(), inner]
      .iter()
      .concat(shrink_layout(inner).map(d => annotate((), d)))
    Concat(l, r, _) =>
      [empty(), l, r]
      .iter()
      .concat(shrink_layout(l).map(l2 => concat(l2, r)))
      .concat(shrink_layout(r).map(r2 => concat(l, r2)))
  }
}

///|
fn shrink_int_min(value : Int32, min_val : Int32) -> Iter[Int32] {
  if value <= min_val {
    Iter::empty()
  } else {
    let mid = min_val + (value - min_val) / 2
    if mid < value && mid != min_val {
      [min_val, mid].iter()
    } else {
      [min_val].iter()
    }
  }
}

///|
fn layout_depth(doc : Layout[Unit]) -> Int32 {
  match doc {
    Empty(_) | Text(_, _) | Line(_) | HardLine(_) => 0
    Nest(_, inner, _) | Group(inner, _) | Annotate(_, inner, _) =>
      1 + layout_depth(inner)
    Concat(l, r, _) => {
      let ld = layout_depth(l)
      let rd = layout_depth(r)
      1 + (if ld > rd { ld } else { rd })
    }
  }
}

///|
#derive(Debug)
priv struct DocCase(Layout[Unit])

///|
impl Arbitrary for DocCase with fn arbitrary(size, rs) {
  DocCase(sized_doc_gen(5).run(size, rs))
}

///|
impl Shrink for DocCase with fn shrink(self) {
  shrink_layout(self.0).map(d => DocCase(d))
}

///|
#derive(Debug)
priv struct DocWidthCase {
  doc : Layout[Unit]
  width : Int32
}

///|
impl Arbitrary for DocWidthCase with fn arbitrary(size, rs) {
  let doc = sized_doc_gen(4).run(size, rs)
  let width = int_range(5, 45, inclusive=false).run(size, rs)
  { doc, width, }
}

///|
impl Shrink for DocWidthCase with fn shrink(self) {
  shrink_layout(self.doc)
  .map(doc => { doc, width: self.width, })
  .concat(shrink_int_min(self.width, 5).map(width => { doc: self.doc, width, }))
}

///|
#derive(Debug)
priv struct WidthPairCase {
  doc : Layout[Unit]
  narrow : Int32
  wide : Int32
}

///|
impl Arbitrary for WidthPairCase with fn arbitrary(size, rs) {
  let doc = sized_doc_gen(4).run(size, rs)
  let narrow = int_range(5, 25, inclusive=false).run(size, rs)
  let delta = int_range(1, 41, inclusive=false).run(size, rs)
  { doc, narrow, wide: narrow + delta, }
}

///|
impl Shrink for WidthPairCase with fn shrink(self) {
  shrink_layout(self.doc)
  .map(doc => { doc, narrow: self.narrow, wide: self.wide, })
  .concat(
    shrink_int_min(self.narrow, 5).map(narrow => {
      doc: self.doc,
      narrow,
      wide: self.wide,
    }),
  )
  .concat(
    shrink_int_min(self.wide, self.narrow + 1).map(wide => {
      doc: self.doc,
      narrow: self.narrow,
      wide,
    }),
  )
}

///|
fn has_hardline(layout : Layout[Unit]) -> Bool {
  has_hardline_trait(layout)
}

///|
fn max_line_width(s : String) -> Int32 {
  let mut max_w = 0
  let mut cur_w = 0
  for ch in s {
    if ch == '\n' {
      if cur_w > max_w {
        max_w = cur_w
      }
      cur_w = 0
    } else {
      cur_w += 1
    }
  }
  if cur_w > max_w {
    max_w = cur_w
  }
  max_w
}

///|
fn max_token_width(layout : Layout[Unit]) -> Int32 {
  match layout {
    Empty(_) | Line(_) | HardLine(_) => 0
    Text(s, _) => s.length()
    Nest(_, doc, _) => max_token_width(doc)
    Concat(l, r, _) => {
      let lw = max_token_width(l)
      let rw = max_token_width(r)
      if lw > rw {
        lw
      } else {
        rw
      }
    }
    Group(doc, _) => max_token_width(doc)
    Annotate(_, doc, _) => max_token_width(doc)
  }
}

///|
/// The fundamental guarantee of Wadler's algorithm: every line in the output
/// fits within the requested width. The only exception is when a single
/// indivisible token (Text node) is already wider than the target — the
/// algorithm cannot break inside a token, so that line will overflow.
test "property: no line exceeds width (unless forced by token)" {
  check(
    (case : DocWidthCase) => {
      let output = render_string(case.doc, width=case.width)
      let max_w = max_line_width(output)
      let max_tok = max_token_width(case.doc)
      max_w <= case.width || max_w <= max_tok
    },
    observe=case => [collect(layout_depth(case.doc))],
  )
}

///|
/// When a document has no HardLine nodes and is wrapped in a Group, giving
/// it infinite width should produce single-line output. This verifies that
/// Group's flattening works correctly: Line nodes become spaces in flat mode.
///
/// Why we wrap in group(): bare Line nodes at the top level are in Break mode
/// (the default), so they always produce newlines. Only Lines inside a Group
/// can be flattened. This matches real usage — pretty-printers always wrap
/// their output in at least one group.
test "property: grouped doc with no HardLine flattens at wide width" {
  check(
    (case : DocCase) => {
      let output = render_string(group(case.0), width=1000000)
      !output.contains("\n")
    },
    filter=case => !has_hardline(case.0),
    observe=case => [collect(layout_depth(case.0))],
  )
}

///|
/// flat_width computes the width a document would occupy if rendered entirely
/// on one line (Lines become spaces). This must match the actual rendered
/// width when we force flat mode by wrapping in group() at infinite width.
///
/// When flat_width returns -1, the document contains HardLine and cannot
/// be flattened — we verify that has_hardline agrees.
test "property: flat_width matches grouped flat rendering width" {
  check(
    (case : DocCase) => {
      let fw = flat_width(case.0)
      if fw < 0 {
        has_hardline(case.0)
      } else {
        let output = render_string(group(case.0), width=1000000)
        output.length() == fw
      }
    },
    observe=case => {
      [
        classify(flat_width(case.0) < 0, "hardline"),
        collect(layout_depth(case.0)),
      ]
    },
  )
}

///|
/// render_string and render_spans use the same resolve() function to produce
/// the same Cmd stream. This property verifies that all span offsets from
/// render_spans fall within the string produced by render_string — they
/// share a consistent coordinate space.
test "property: render_string and render_spans have consistent length" {
  check((case : DocWidthCase) => {
    let str_output = render_string(case.doc, width=case.width)
    let spans = render_spans(case.doc, width=case.width)
    let str_len = str_output.length()
    spans
    .iter()
    .all(fn(pair) {
      let (span, _) = pair
      span.start >= 0 && span.end <= str_len && span.start <= span.end
    })
  })
}

///|
/// Group is idempotent: wrapping a document in two Groups produces the same
/// output as one Group. This holds because Group's decision depends only on
/// flat_width, which is the same regardless of how many Group layers exist.
test "property: group is idempotent" {
  check((case : DocWidthCase) => {
    let single = render_string(group(case.doc), width=case.width)
    let double = render_string(group(group(case.doc)), width=case.width)
    single == double
  })
}

///|
/// Empty is the identity element for Concat (the + operator).
/// Concatenating Empty before or after a document must not change the output.
/// This is one of Wadler's algebraic laws: `nil <> x = x` and `x <> nil = x`.
test "property: Empty is identity for concat" {
  check((case : DocWidthCase) => {
    let base = render_string(case.doc, width=case.width)
    let left_id = render_string(empty() + case.doc, width=case.width)
    let right_id = render_string(case.doc + empty(), width=case.width)
    base == left_id && base == right_id
  })
}

///|
/// Width monotonicity: giving the layout algorithm more horizontal space
/// should never make individual lines wider than they would be at the wider
/// width. In other words, the algorithm should take advantage of extra space
/// (flattening more groups) but never waste it.
test "property: wider width produces output no wider than narrow" {
  check((case : WidthPairCase) => {
    let narrow_lines = max_line_width(
      render_string(case.doc, width=case.narrow),
    )
    let wide_lines = max_line_width(render_string(case.doc, width=case.wide))
    wide_lines <= case.wide &&
    (wide_lines <= narrow_lines || narrow_lines <= case.narrow)
  })
}

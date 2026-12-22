///|
using @quickcheck {
  check,
  classify,
  int_range,
  elements,
  trait Arbitrary,
  trait Shrink,
}

///|
using @text_change {type ChangeSet, type Edit}

///|
fn make_range(start : Int32, end : Int32) -> @diagnostic.TextRange raise {
  @diagnostic.TextRange::from_offsets(start, end)
}

///|
fn gen_words() -> @quickcheck.Generator[Array[String]] {
  let vocab = ["alpha", "beta", "gamma", "delta", "item", "entry"]
  int_range(2, 6, inclusive=true).flat_map(n => {
    elements(vocab).array_with_size(n)
  })
}

///|
#derive(Debug)
priv struct RealignCase {
  words : Array[String]
  insert_idx : Int32
  rename_idx : Int32
  multi_edit : Bool
}

///|
impl Arbitrary for RealignCase with fn arbitrary(size, rs) {
  gen_words()
  .flat_map(words => {
    let last = words.length() - 1
    int_range(0, last, inclusive=true).flat_map(insert_idx => {
      int_range(insert_idx, last, inclusive=true).zip_with(
        elements([true, false]),
        (rename_idx, multi_edit) => {
          words,
          insert_idx,
          rename_idx,
          multi_edit,
        },
      )
    })
  })
  .run(size, rs)
}

///|
impl Shrink for RealignCase with fn shrink(self) {
  let shrink_words = Shrink::shrink(self.words)
    .filter(words => words.length() >= 2)
    .map(words => {
      let last = words.length() - 1
      let insert_idx = @cmp.minimum(self.insert_idx, last)
      let rename_idx = @cmp.maximum(
        insert_idx,
        @cmp.minimum(self.rename_idx, last),
      )
      { ..self, words, insert_idx, rename_idx, }
    })
  let shrink_multi = Shrink::shrink(self.multi_edit).map(multi_edit => {
    ..self,
    multi_edit,
  })
  shrink_words.concat(shrink_multi)
}

///|
#derive(Debug)
priv struct AdvanceCase {
  words : Array[String]
  prefix_insert : String
}

///|
impl Arbitrary for AdvanceCase with fn arbitrary(size, rs) {
  let prefixes = ["/* */ ", "   ", "// 1\n", "/* 123 */ "]
  gen_words()
  .zip_with(elements(prefixes), (words, prefix_insert) => {
    words,
    prefix_insert,
  })
  .run(size, rs)
}

///|
impl Shrink for AdvanceCase with fn shrink(self) {
  Shrink::shrink(self.words)
  .filter(words => words.length() >= 2)
  .map(words => { ..self, words, })
}

///|
fn extract_word_spans(
  src : String,
  key : String,
) -> Array[@projection.LeafSpan] raise {
  let spans : Array[@projection.LeafSpan] = []
  for rest = src[:], offset = 0 {
    match rest {
      [] => break
      ['a'..<='z' | 'A'..<='Z', ..] => {
        let start = offset
        let mut cur = rest
        let mut end = offset
        while true {
          match cur {
            ['a'..<='z' | 'A'..<='Z', .. tail] => {
              cur = tail
              end += 1
            }
            _ => break
          }
        }
        spans.push(@projection.LeafSpan(range=make_range(start, end), key~))
        continue cur, end
      }
      [_, .. tail] => continue tail, offset + 1
    }
  }
  spans
}

///|
fn all_ids_unique(
  leaves : ReadOnlyArray[@projection.IdentifiedLeaf[String]],
) -> Bool {
  for i in 0..<leaves.length() {
    for j in (i + 1)..<leaves.length() {
      if leaves[i].id == leaves[j].id {
        return false
      }
    }
  }
  true
}

///|
test "property: realign preserves untouched IDs and allocates collision-free IDs across single and multi-edit ChangeSets" {
  check(
    (tc : RealignCase) => {
      let src0 = tc.words.join(" ")
      let spans0 = extract_word_spans(src0, "item")
      let initial_leaves = [
        for i, span in spans0 => {
          @projection.IdentifiedLeaf(
            range=span.range,
            key="item",
            id="item#\{i}",
          )
        }
      ]
      let baseline = @projection.IdentityBaseline(initial_leaves[:])
      let seeded_pool = @projection.StringIdPool(
        format=fn(key, idx) { "\{key}#\{idx}" },
        baseline~,
      )
      let ins_span = spans0[tc.insert_idx].range
      let ren_span = spans0[tc.rename_idx].range
      let edits : Array[Edit] = [
        {
          start: ins_span.start.value,
          end: ins_span.start.value,
          text: "fresh ",
        },
        ..if tc.multi_edit && tc.insert_idx < tc.rename_idx {
          [
            Edit::{
              start: ren_span.start.value,
              end: ren_span.end.value,
              text: "omega",
            },
          ]
        },
      ]
      let cs = ChangeSet::without_source(
        old_length=src0.length(),
        edits=edits[:],
      )
      let src1 = cs.apply(src0)
      let spans1 = extract_word_spans(src1, "item")
      let aligned = baseline.follow_edits([cs][:], to=spans1[:], allocate=leaf => {
          seeded_pool.allocate(leaf)
        }).leaves
      guard aligned.length() == spans1.length() && all_ids_unique(aligned) else {
        return false
      }
      for i in 0..<tc.insert_idx {
        guard aligned[i].id == initial_leaves[i].id else { return false }
      }
      let fresh_id = aligned[tc.insert_idx].id
      guard !initial_leaves.iter().any(leaf => leaf.id == fresh_id) else {
        return false
      }
      for i in tc.insert_idx..<initial_leaves.length() {
        guard aligned[i + 1].id == initial_leaves[i].id else { return false }
      }
      true
    },
    observe=tc => {
      [
        classify(tc.multi_edit && tc.insert_idx < tc.rename_idx, "multi-edit"),
        classify(tc.insert_idx == 0, "insert-at-start"),
      ]
    },
    counterexample_context=tc => "src0=\{tc.words.join(" ")}",
  )
}

///|
test "property: IdentityBaseline::from_leaves and follow_edits preserve IDs across shifted and cumulative edits" {
  check(
    (tc : AdvanceCase) => {
      let pool = @projection.StringIdPool(format=fn(key, idx) {
        "\{key}:\{idx}"
      })
      let src0 = "\{tc.words.join("; ")};"
      let spans0 = extract_word_spans(src0, "entry")
      let b0 = @projection.IdentityBaseline::from_leaves(spans0[:], allocate=leaf => {
        pool.allocate(leaf)
      })
      let c1 = ChangeSet::without_source(old_length=src0.length(), edits=[
        { start: 0, end: 0, text: tc.prefix_insert, },
      ])
      let src1 = c1.apply(src0)
      let b1 = b0.follow_edits(
        [c1][:],
        to=extract_word_spans(src1, "entry")[:],
        allocate=leaf => pool.allocate(leaf),
      )
      guard b1.leaves.length() == b0.leaves.length() &&
        all_ids_unique(b1.leaves) &&
        b0.leaves
        .iter()
        .zip(b1.leaves.iter())
        .all(pair => pair.0.id == pair.1.id) else {
        return false
      }
      let c2 = ChangeSet::without_source(old_length=src1.length(), edits=[
        { start: src1.length(), end: src1.length(), text: " appended;", },
      ])
      let src2 = c2.apply(src1)
      let b2 = b1.follow_edits(
        [c2][:],
        to=extract_word_spans(src2, "entry")[:],
        allocate=leaf => pool.allocate(leaf),
      )
      b2.leaves.length() == b1.leaves.length() + 1 &&
      all_ids_unique(b2.leaves) &&
      b1.leaves.iter().zip(b2.leaves.iter()).all(pair => pair.0.id == pair.1.id)
    },
    counterexample_context=tc => "src0=\{tc.words.join("; ")};",
  )
}

///|
test "follow_edits keeps a survivor's ID through ordered edits and rejects a composed collision" {
  // Initial: "x a" -> x has id 0 at [0, 1), a has id 1 at [2, 3), both key "word".
  let baseline = @projection.IdentityBaseline(
    [
      @projection.IdentifiedLeaf(range=make_range(0, 1), key="word", id=0),
      @projection.IdentifiedLeaf(range=make_range(2, 3), key="word", id=1),
    ][:],
  )
  // Step 1: "x a" -> "x 1" (replace "a" at [2, 3) with "1")
  let s1 = ChangeSet::without_source(old_length=3, edits=[
    { start: 2, end: 3, text: "1", },
  ])
  // Step 2: "x 1" -> "1" (delete "x " at [0, 2))
  let s2 = ChangeSet::without_source(old_length=3, edits=[
    { start: 0, end: 2, text: "", },
  ])
  // Step 3: "1" -> "a" (replace "1" at [0, 1) with "a")
  let s3 = ChangeSet::without_source(old_length=1, edits=[
    { start: 0, end: 1, text: "a", },
  ])
  let new_leaves = [@projection.LeafSpan(range=make_range(0, 1), key="word")]

  // Ordered projection: x -> [0, 0), a -> [0, 1) => surviving a keeps ID 1.
  let mut next_step_id = 2
  let ordered = baseline.follow_edits([s1, s2, s3][:], to=new_leaves[:], allocate=_ => {
      let id = next_step_id
      next_step_id += 1
      id
    }).leaves
  assert_eq(ordered.length(), 1)
  assert_eq(ordered[0].id, 1)

  // Collapsed/composed projection: both x and a map to [0, 1) => ambiguous!
  // Must NOT steal deleted x's ID (0); must allocate fresh ID (2).
  let composed = s1.compose(s2).compose(s3)
  let mut next_comp_id = 2
  let fallback = baseline.follow_edits([composed][:], to=new_leaves[:], allocate=_ => {
      let id = next_comp_id
      next_comp_id += 1
      id
    }).leaves
  assert_eq(fallback.length(), 1)
  assert_eq(fallback[0].id, 2)
}

///|
test "rematch_by_unique_key never transfers a deleted leaf's ID through ambiguous keys" {
  // Baseline "x a": x id 0 at [0, 1), a id 1 at [2, 3), both key "word".
  let baseline = @projection.IdentityBaseline(
    [
      @projection.IdentifiedLeaf(range=make_range(0, 1), key="word", id=0),
      @projection.IdentifiedLeaf(range=make_range(2, 3), key="word", id=1),
    ][:],
  )
  // Without transition history, the surviving "a" at [0, 1) cannot be told
  // apart from the deleted "x" that also occupied [0, 1).
  let new_leaves = [@projection.LeafSpan(range=make_range(0, 1), key="word")]
  // Positional matching on unprojected ranges would transfer x's ID 0.
  let positional = baseline.follow_edits([], to=new_leaves[:], allocate=_ => 2)
  assert_eq(positional.leaves[0].id, 0)
  let by_key = baseline.rematch_by_unique_key(to=new_leaves[:], allocate=_ => 2)
  assert_eq(by_key.leaves[0].id, 2)
}

///|
test "rematch_by_unique_key keeps IDs of keys unique on both sides regardless of position" {
  let baseline = @projection.IdentityBaseline(
    [
      @projection.IdentifiedLeaf(range=make_range(0, 1), key="a", id=0),
      @projection.IdentifiedLeaf(range=make_range(4, 5), key="b", id=1),
      @projection.IdentifiedLeaf(range=make_range(8, 9), key="c", id=2),
      @projection.IdentifiedLeaf(range=make_range(12, 13), key="c", id=3),
    ][:],
  )
  let mut next_id = 10
  let advanced = baseline.rematch_by_unique_key(
    to=[
        @projection.LeafSpan(range=make_range(0, 1), key="d"),
        @projection.LeafSpan(range=make_range(20, 21), key="b"),
        @projection.LeafSpan(range=make_range(30, 31), key="a"),
        @projection.LeafSpan(range=make_range(40, 41), key="c"),
      ][:],
    allocate=_ => {
      let id = next_id
      next_id += 1
      id
    },
  )
  // "a" and "b" are unique on both sides; "c" was duplicated in the baseline
  // and "d" is new, so both receive fresh IDs in source order.
  assert_eq(advanced.leaves.iter().map(leaf => (leaf.key, leaf.id)).collect(), [
    ("d", 10),
    ("b", 1),
    ("a", 0),
    ("c", 11),
  ])
  assert_eq(advanced.leaves[1].range, make_range(20, 21))
}

///|
test "rematch_by_unique_key gives fresh IDs when one baseline key splits into repeated new leaves" {
  let baseline = @projection.IdentityBaseline(
    [@projection.IdentifiedLeaf(range=make_range(0, 1), key="a", id=0)][:],
  )
  let mut next_id = 1
  let advanced = baseline.rematch_by_unique_key(
    to=[
        @projection.LeafSpan(range=make_range(0, 1), key="a"),
        @projection.LeafSpan(range=make_range(2, 3), key="a"),
      ][:],
    allocate=_ => {
      let id = next_id
      next_id += 1
      id
    },
  )
  // Neither new "a" can be identified with the old one, so neither inherits 0.
  assert_eq(advanced.leaves.iter().map(leaf => leaf.id).collect(), [1, 2])
}

///|
test "follow_edits with no edits keeps every unchanged leaf's ID and leaves the baseline untouched" {
  let baseline = @projection.IdentityBaseline(
    [
      @projection.IdentifiedLeaf(range=make_range(0, 1), key="a", id=0),
      @projection.IdentifiedLeaf(range=make_range(2, 3), key="b", id=1),
    ][:],
  )
  let before = baseline.leaves.iter().collect()
  let same = baseline.follow_edits(
    [],
    to=[
        @projection.LeafSpan(range=make_range(0, 1), key="a"),
        @projection.LeafSpan(range=make_range(2, 3), key="b"),
      ][:],
    allocate=_ => abort("no leaf is new"),
  )
  assert_eq(same.leaves.iter().map(leaf => leaf.id).collect(), [0, 1])
  let _ = baseline.rematch_by_unique_key(to=[][:], allocate=_ => 9)
  assert_eq(baseline.leaves.iter().collect(), before)
}

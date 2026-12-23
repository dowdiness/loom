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
) -> Array[@projection.LeafSpan[String]] raise {
  let spans : Array[@projection.LeafSpan[String]] = []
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
  leaves : ReadOnlyArray[@projection.IdentifiedLeaf[String, String]],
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
      let aligned = baseline.follow_or_rescue([cs][:], to=spans1[:], allocate=leaf => {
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
test "property: IdentityBaseline::from_leaves and follow_or_rescue preserve IDs across shifted and cumulative edits" {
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
      let b1 = b0.follow_or_rescue(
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
      let b2 = b1.follow_or_rescue(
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
test "follow_or_rescue keeps a survivor's ID through ordered edits and rejects a composed collision" {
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
  let ordered = baseline.follow_or_rescue([s1, s2, s3][:], to=new_leaves[:], allocate=_ => {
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
  let fallback = baseline.follow_or_rescue([composed][:], to=new_leaves[:], allocate=_ => {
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
  let positional = baseline.follow_or_rescue([], to=new_leaves[:], allocate=_ => {
    2
  })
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
test "follow_or_rescue with no edits keeps every unchanged leaf's ID and leaves the baseline untouched" {
  let baseline = @projection.IdentityBaseline(
    [
      @projection.IdentifiedLeaf(range=make_range(0, 1), key="a", id=0),
      @projection.IdentifiedLeaf(range=make_range(2, 3), key="b", id=1),
    ][:],
  )
  let before = baseline.leaves.iter().collect()
  let same = baseline.follow_or_rescue(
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

///|
#derive(Eq, Hash, @debug.Debug)
priv enum MiniLeafKey {
  Frame
  Atom(String)
}

///|
fn MiniLeafKey::edge_edit(self : MiniLeafKey) -> @projection.EdgeEdit {
  match self {
    Frame => RetireId
    Atom(_) => KeepId
  }
}

///|
test "follow_untouched retires overwritten leaves without overlap rescue" {
  // Initial: "alpha beta" -> alpha [0, 5) id 0, beta [6, 10) id 1.
  let baseline = @projection.IdentityBaseline(
    [
      @projection.IdentifiedLeaf(range=make_range(0, 5), key="word", id=0),
      @projection.IdentifiedLeaf(range=make_range(6, 10), key="word", id=1),
    ][:],
  )
  // Same-spelling replacement of "alpha" at [0, 5) -> "alpha":
  // follow_or_rescue rescues id 0, while follow_untouched must retire it.
  let same_spelling = ChangeSet::without_source(old_length=10, edits=[
    { start: 0, end: 5, text: "alpha", },
  ])
  let same_leaves = [
    @projection.LeafSpan(range=make_range(0, 5), key="word"),
    @projection.LeafSpan(range=make_range(6, 10), key="word"),
  ]
  let mut heuristic_id = 10
  let heuristic = baseline.follow_or_rescue(
    [same_spelling][:],
    to=same_leaves[:],
    allocate=_ => {
      let id = heuristic_id
      heuristic_id += 1
      id
    },
  )
  assert_eq(heuristic.leaves.iter().map(leaf => leaf.id).collect(), [0, 1])

  let mut strict_id = 10
  let strict = baseline.follow_untouched(
    [same_spelling][:],
    to=same_leaves[:],
    allocate=_ => {
      let id = strict_id
      strict_id += 1
      id
    },
  )
  assert_eq(strict.leaves.iter().map(leaf => leaf.id).collect(), [10, 1])

  // Interior single-character edit ("alpha" -> "aXpha") also retires id 0.
  let interior_edit = ChangeSet::without_source(old_length=10, edits=[
    { start: 1, end: 2, text: "X", },
  ])
  let mut interior_id = 20
  let after_interior = baseline.follow_untouched(
    [interior_edit][:],
    to=same_leaves[:],
    allocate=_ => {
      let id = interior_id
      interior_id += 1
      id
    },
  )
  assert_eq(after_interior.leaves.iter().map(leaf => leaf.id).collect(), [20, 1])
}

///|
test "follow_untouched never resurrects a leaf retired in an intermediate edit" {
  // Initial: "alpha beta" -> alpha [0, 5) id 0, beta [6, 10) id 1.
  let baseline = @projection.IdentityBaseline(
    [
      @projection.IdentifiedLeaf(range=make_range(0, 5), key="word", id=0),
      @projection.IdentifiedLeaf(range=make_range(6, 10), key="word", id=1),
    ][:],
  )
  // Step 1: edit inside "alpha" ("alpha" -> "a1pha"), then Step 2: restore "alpha".
  let corrupt = ChangeSet::without_source(old_length=10, edits=[
    { start: 1, end: 2, text: "1", },
  ])
  let restore = ChangeSet::without_source(old_length=10, edits=[
    { start: 1, end: 2, text: "l", },
  ])
  let leaves = [
    @projection.LeafSpan(range=make_range(0, 5), key="word"),
    @projection.LeafSpan(range=make_range(6, 10), key="word"),
  ]
  let mut next_id = 2
  let result = baseline.follow_untouched([corrupt, restore][:], to=leaves[:], allocate=_ => {
    let id = next_id
    next_id += 1
    id
  })
  assert_eq(result.leaves.iter().map(leaf => leaf.id).collect(), [2, 1])
}

///|
test "follow_untouched edge rules distinguish KeepId vs RetireId on insertions, token merges, and adjacent edits" {
  // Initial: "bd" at [0, 2) id 0.
  let baseline = @projection.IdentityBaseline(
    [@projection.IdentifiedLeaf(range=make_range(0, 2), key="atom", id=0)][:],
  )
  // Pure insertion at the right edge that keeps lexical extent unchanged: "bd" -> "bd ".
  let insert_space = ChangeSet::without_source(old_length=2, edits=[
    { start: 2, end: 2, text: " ", },
  ])
  let unchanged_leaf = [
    @projection.LeafSpan(range=make_range(0, 2), key="atom"),
  ]
  let keep_edge = baseline.follow_untouched(
    [insert_space][:],
    to=unchanged_leaf[:],
    allocate=_ => 1,
  )
  assert_eq(keep_edge.leaves.iter().map(leaf => leaf.id).collect(), [0])

  let retire_edge = baseline.follow_untouched(
    [insert_space][:],
    to=unchanged_leaf[:],
    allocate=_ => 1,
    on_edge=_ => RetireId,
  )
  assert_eq(retire_edge.leaves.iter().map(leaf => leaf.id).collect(), [1])

  // Pure insertion at the right edge that merges into the token: "bd" -> "bdx" [0, 3).
  // Even under KeepId, the exact projected range [0, 2) no longer matches [0, 3).
  let merge_letter = ChangeSet::without_source(old_length=2, edits=[
    { start: 2, end: 2, text: "x", },
  ])
  let grown_leaf = [@projection.LeafSpan(range=make_range(0, 3), key="atom")]
  let merged = baseline.follow_untouched([merge_letter][:], to=grown_leaf[:], allocate=_ => {
    2
  })
  assert_eq(merged.leaves.iter().map(leaf => leaf.id).collect(), [2])

  // Adjacent replacement ending right at start: "  bd" -> "xbd" ([0, 2) -> "x").
  let padded = @projection.IdentityBaseline(
    [@projection.IdentifiedLeaf(range=make_range(2, 4), key="atom", id=0)][:],
  )
  let adjacent_replace = ChangeSet::without_source(old_length=4, edits=[
    { start: 0, end: 2, text: "x", },
  ])
  let shifted_leaf = [@projection.LeafSpan(range=make_range(1, 3), key="atom")]
  let adjacent_keep = padded.follow_untouched(
    [adjacent_replace][:],
    to=shifted_leaf[:],
    allocate=_ => 3,
  )
  assert_eq(adjacent_keep.leaves.iter().map(leaf => leaf.id).collect(), [0])
  let adjacent_retire = padded.follow_untouched(
    [adjacent_replace][:],
    to=shifted_leaf[:],
    allocate=_ => 3,
    on_edge=_ => RetireId,
  )
  assert_eq(adjacent_retire.leaves.iter().map(leaf => leaf.id).collect(), [3])
}

///|
test "follow_untouched with typed enum keys separates atom edge survival from whole-literal frame retirement" {
  // Source: "bd sd" -> whole Frame [0, 5), Atom("bd") [0, 2) and Atom("sd") [3, 5).
  let baseline = @projection.IdentityBaseline(
    [
      @projection.IdentifiedLeaf(range=make_range(0, 5), key=Frame, id=0),
      @projection.IdentifiedLeaf(range=make_range(0, 2), key=Atom("bd"), id=1),
      @projection.IdentifiedLeaf(range=make_range(3, 5), key=Atom("sd"), id=2),
    ][:],
  )
  // Insert " hh" at the end of the literal: "bd sd" -> "bd sd hh".
  let append_atom = ChangeSet::without_source(old_length=5, edits=[
    { start: 5, end: 5, text: " hh", },
  ])
  let next_leaves = [
    @projection.LeafSpan(range=make_range(0, 8), key=Frame),
    @projection.LeafSpan(range=make_range(0, 2), key=Atom("bd")),
    @projection.LeafSpan(range=make_range(3, 5), key=Atom("sd")),
    @projection.LeafSpan(range=make_range(6, 8), key=Atom("hh")),
  ]
  let mut next_id = 10
  let after_append = baseline.follow_untouched(
    [append_atom][:],
    to=next_leaves[:],
    allocate=_ => {
      let id = next_id
      next_id += 1
      id
    },
    on_edge=MiniLeafKey::edge_edit,
  )
  assert_eq(after_append.leaves.iter().map(leaf => leaf.id).collect(), [
    10, 1, 2, 11,
  ])

  // Pure insertion right at the frame's outer boundary ("bd sd" -> " bd sd"):
  // Frame shifts to [1, 6) but retires on edge touch while both atoms survive.
  let leading_space = ChangeSet::without_source(old_length=5, edits=[
    { start: 0, end: 0, text: " ", },
  ])
  let shifted_leaves = [
    @projection.LeafSpan(range=make_range(1, 6), key=Frame),
    @projection.LeafSpan(range=make_range(1, 3), key=Atom("bd")),
    @projection.LeafSpan(range=make_range(4, 6), key=Atom("sd")),
  ]
  let mut shifted_id = 20
  let after_prefix = baseline.follow_untouched(
    [leading_space][:],
    to=shifted_leaves[:],
    allocate=_ => {
      let id = shifted_id
      shifted_id += 1
      id
    },
    on_edge=MiniLeafKey::edge_edit,
  )
  assert_eq(after_prefix.leaves.iter().map(leaf => leaf.id).collect(), [
    20, 1, 2,
  ])
}

///|
test "follow_untouched_range and baseline methods raise OutOfBounds consistently" {
  let range = make_range(2, 5)
  assert_eq(@projection.follow_untouched_range(range, [][:]), Some(range))

  // Zero-length range [3, 3): pure insertion at 3 survives KeepId (shifting
  // past the insertion under ChangeSet::project_range's default After/Before
  // bias to [5, 5)), and retires under RetireId.
  let point = make_range(3, 3)
  let insert_at_3 = ChangeSet::without_source(old_length=6, edits=[
    { start: 3, end: 3, text: "xy", },
  ])
  assert_eq(
    @projection.follow_untouched_range(point, [insert_at_3][:], on_edge=KeepId),
    Some(make_range(5, 5)),
  )
  assert_eq(
    @projection.follow_untouched_range(
      point,
      [insert_at_3][:],
      on_edge=RetireId,
    ),
    None,
  )

  // Deleting strictly around [3, 3) retires under both edge rules.
  let delete_around = ChangeSet::without_source(old_length=6, edits=[
    { start: 1, end: 5, text: "", },
  ])
  assert_eq(
    @projection.follow_untouched_range(
      point,
      [delete_around][:],
      on_edge=KeepId,
    ),
    None,
  )
  assert_eq(
    @projection.follow_untouched_range(
      point,
      [delete_around][:],
      on_edge=RetireId,
    ),
    None,
  )

  // Out-of-bounds range raises ChangeError::OutOfBounds across all edit-following APIs.
  let empty_short = ChangeSet::empty(3)
  let baseline = @projection.IdentityBaseline(
    [@projection.IdentifiedLeaf(range~, key="k", id=0)][:],
  )
  let err_range = try {
    let _ = @projection.follow_untouched_range(range, [empty_short][:])
    None
  } catch {
    err => Some(err)
  }
  guard err_range is Some(@text_change.ChangeError::OutOfBounds(..)) else {
    fail("expected OutOfBounds from follow_untouched_range")
  }
  let err_surviving = try {
    let _ = baseline.surviving_after([empty_short][:])
    None
  } catch {
    err => Some(err)
  }
  guard err_surviving is Some(@text_change.ChangeError::OutOfBounds(..)) else {
    fail("expected OutOfBounds from surviving_after")
  }
  let err_follow = try {
    let _ = baseline.follow_or_rescue([empty_short][:], to=[][:], allocate=_ => {
      1
    })
    None
  } catch {
    err => Some(err)
  }
  guard err_follow is Some(@text_change.ChangeError::OutOfBounds(..)) else {
    fail("expected OutOfBounds from follow_or_rescue")
  }
}

///|
test "surviving_after + reconcile_exact steps per edit identically to follow_untouched" {
  let baseline = @projection.IdentityBaseline(
    [
      @projection.IdentifiedLeaf(range=make_range(0, 5), key=Frame, id=0),
      @projection.IdentifiedLeaf(range=make_range(0, 2), key=Atom("bd"), id=1),
      @projection.IdentifiedLeaf(range=make_range(3, 5), key=Atom("sd"), id=2),
    ][:],
  )
  // Edit 1: prefix space ("bd sd" -> " bd sd") -> Frame retires, atoms shift to [1,3) and [4,6)
  let e1 = ChangeSet::without_source(old_length=5, edits=[
    { start: 0, end: 0, text: " ", },
  ])
  // Edit 2: overwrite second atom (" bd sd" -> " bd xx") -> Atom("sd") retires, Atom("bd") stays at [1,3)
  let e2 = ChangeSet::without_source(old_length=6, edits=[
    { start: 4, end: 6, text: "xx", },
  ])
  // Edit 3: restore second atom (" bd xx" -> " bd sd") -> Atom("sd") stays retired
  let e3 = ChangeSet::without_source(old_length=6, edits=[
    { start: 4, end: 6, text: "sd", },
  ])

  let stepped = baseline
    .surviving_after([e1][:], on_edge=MiniLeafKey::edge_edit)
    .surviving_after([e2][:], on_edge=MiniLeafKey::edge_edit)
    .surviving_after([e3][:], on_edge=MiniLeafKey::edge_edit)
  let batched = baseline.surviving_after(
    [e1, e2, e3][:],
    on_edge=MiniLeafKey::edge_edit,
  )
  assert_eq(stepped, batched)
  assert_eq(stepped.leaves.iter().collect(), [
    @projection.IdentifiedLeaf(range=make_range(1, 3), key=Atom("bd"), id=1),
  ])

  let final_leaves = [
    @projection.LeafSpan(range=make_range(1, 6), key=Frame),
    @projection.LeafSpan(range=make_range(1, 3), key=Atom("bd")),
    @projection.LeafSpan(range=make_range(4, 6), key=Atom("sd")),
  ]
  let mut stepped_id = 10
  let from_stepped = stepped.reconcile_exact(to=final_leaves[:], allocate=_ => {
    let id = stepped_id
    stepped_id += 1
    id
  })
  let mut direct_id = 10
  let from_direct = baseline.follow_untouched(
    [e1, e2, e3][:],
    to=final_leaves[:],
    allocate=_ => {
      let id = direct_id
      direct_id += 1
      id
    },
    on_edge=MiniLeafKey::edge_edit,
  )
  assert_eq(from_stepped, from_direct)
  assert_eq(from_stepped.leaves.iter().map(leaf => leaf.id).collect(), [
    10, 1, 11,
  ])
}

///|
#derive(Debug)
priv struct UntouchedRangeCase {
  range_start : Int32
  range_len : Int32
  e1_start : Int32
  e1_len : Int32
  e1_insert : String
  e2_start : Int32
  e2_len : Int32
  e2_insert : String
}

///|
impl Arbitrary for UntouchedRangeCase with fn arbitrary(size, rs) {
  let texts = ["", "x", "ab", "   "]
  int_range(0, 8, inclusive=true)
  .flat_map(range_start => {
    int_range(0, 8 - range_start, inclusive=true).flat_map(range_len => {
      int_range(0, 8, inclusive=true).flat_map(e1_start => {
        int_range(0, 8 - e1_start, inclusive=true).flat_map(e1_len => {
          elements(texts).flat_map(e1_insert => {
            let len1 = 8 - e1_len + e1_insert.length()
            int_range(0, len1, inclusive=true).flat_map(e2_start => {
              int_range(0, len1 - e2_start, inclusive=true).zip_with(
                elements(texts),
                (e2_len, e2_insert) => {
                  range_start,
                  range_len,
                  e1_start,
                  e1_len,
                  e1_insert,
                  e2_start,
                  e2_len,
                  e2_insert,
                },
              )
            })
          })
        })
      })
    })
  })
  .run(size, rs)
}

///|
impl Shrink for UntouchedRangeCase with fn shrink(_self) {
  Iter::empty()
}

///|
test "property: follow_untouched_range is associative, length-preserving, and monotone across edge rules" {
  check((tc : UntouchedRangeCase) => {
    let range = try! make_range(tc.range_start, tc.range_start + tc.range_len)
    let e1 = try! ChangeSet::without_source(old_length=8, edits=[
      { start: tc.e1_start, end: tc.e1_start + tc.e1_len, text: tc.e1_insert, },
    ])
    let e2 = try! ChangeSet::without_source(old_length=e1.new_length, edits=[
      { start: tc.e2_start, end: tc.e2_start + tc.e2_len, text: tc.e2_insert, },
    ])
    let edits = [e1, e2]
    let keep_all = try! @projection.follow_untouched_range(
      range,
      edits[:],
      on_edge=KeepId,
    )
    let keep_stepped = (try! @projection.follow_untouched_range(
      range,
      [e1][:],
      on_edge=KeepId,
    )).bind(r1 => {
      try! @projection.follow_untouched_range(r1, [e2][:], on_edge=KeepId)
    })
    let retire_all = try! @projection.follow_untouched_range(
      range,
      edits[:],
      on_edge=RetireId,
    )
    let retire_stepped = (try! @projection.follow_untouched_range(
      range,
      [e1][:],
      on_edge=RetireId,
    )).bind(r1 => {
      try! @projection.follow_untouched_range(r1, [e2][:], on_edge=RetireId)
    })
    let length_ok = match keep_all {
      Some(r) => r.end.value - r.start.value == tc.range_len
      None => true
    }
    let monotone_ok = match retire_all {
      Some(r) => keep_all == Some(r)
      None => true
    }
    keep_all == keep_stepped &&
    retire_all == retire_stepped &&
    length_ok &&
    monotone_ok
  })
}

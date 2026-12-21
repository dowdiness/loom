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
using @text_change {type ChangeSet, type TextChange}

///|
fn make_range(start : Int32, end : Int32) -> @diagnostic.TextRange raise {
  @diagnostic.TextRange::from_offsets(start, end)
}

///|
#derive(Debug)
priv struct LeafEditCase {
  words : Array[String]
  insert_idx : Int32
  rename_idx : Int32
  prefix_insert : String
  multi_edit : Bool
}

///|
impl Arbitrary for LeafEditCase with fn arbitrary(size, rs) {
  let vocab = ["alpha", "beta", "gamma", "delta", "item", "entry"]
  let prefixes = ["/* */ ", "   ", "// 1\n", "/* 123 */ "]
  let gen = int_range(2, 6, inclusive=true)
    .flat_map(n => elements(vocab).array_with_size(n))
    .flat_map(words => {
      let last = words.length() - 1
      int_range(0, last, inclusive=true).flat_map(insert_idx => {
        int_range(insert_idx, last, inclusive=true).zip_with3(
          elements(prefixes),
          elements([true, false]),
          (rename_idx, prefix_insert, multi_edit) => {
            words,
            insert_idx,
            rename_idx,
            prefix_insert,
            multi_edit,
          },
        )
      })
    })
  gen.run(size, rs)
}

///|
impl Shrink for LeafEditCase with fn shrink(self) {
  let shrink_words = Shrink::shrink(self.words)
    .filter(words => words.length() >= 2)
    .map(words => {
      let last = words.length() - 1
      let insert_idx = if self.insert_idx > last {
        last
      } else {
        self.insert_idx
      }
      let rename_idx = if self.rename_idx > last {
        last
      } else if self.rename_idx < insert_idx {
        insert_idx
      } else {
        self.rename_idx
      }
      { ..self, words, insert_idx, rename_idx }
    })
  let shrink_multi = Shrink::shrink(self.multi_edit).map(multi_edit => {
    ..self,
    multi_edit,
  })
  shrink_words.concat(shrink_multi)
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
      ['a'..='z' | 'A'..='Z', ..] => {
        let start = offset
        let mut cur = rest
        let mut end = offset
        while true {
          match cur {
            ['a'..='z' | 'A'..='Z', .. tail] => {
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
    (tc : LeafEditCase) => {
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
      let changes : Array[TextChange] = [
        ReplaceRange(
          start=ins_span.start.value,
          delete_len=0,
          inserted="fresh ",
        ),
        ..if tc.multi_edit && tc.insert_idx < tc.rename_idx {
          [
            TextChange::ReplaceRange(
              start=ren_span.start.value,
              delete_len=ren_span.end.value - ren_span.start.value,
              inserted="omega",
            ),
          ]
        },
      ]
      let cs = ChangeSet(source_length=src0.length(), changes~)
      let src1 = cs.apply(src0).unwrap()
      let spans1 = extract_word_spans(src1, "item")
      let aligned = baseline.realign(spans1[:], cs, allocate=leaf => {
        seeded_pool.allocate(leaf)
      })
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
    observe=tc => [
      classify(tc.multi_edit && tc.insert_idx < tc.rename_idx, "multi-edit"),
      classify(tc.insert_idx == 0, "insert-at-start"),
    ],
    counterexample_context=tc => "src0=\{tc.words.join(" ")}",
  )
}

///|
test "property: IdentityBaseline::from_leaves and advance preserve IDs across shifted and cumulative edits" {
  check(
    (tc : LeafEditCase) => {
      let pool = @projection.StringIdPool(format=fn(key, idx) {
        "\{key}:\{idx}"
      })
      let src0 = "\{tc.words.join("; ")};"
      let spans0 = extract_word_spans(src0, "entry")
      let b0 = @projection.IdentityBaseline::from_leaves(spans0[:], allocate=leaf => {
        pool.allocate(leaf)
      })
      let c1 = ChangeSet(source_length=src0.length(), changes=[
        ReplaceRange(start=0, delete_len=0, inserted=tc.prefix_insert),
      ])
      let src1 = c1.apply(src0).unwrap()
      let b1 = b0.advance(extract_word_spans(src1, "entry")[:], c1, allocate=leaf => {
        pool.allocate(leaf)
      })
      guard b1.leaves.length() == b0.leaves.length() &&
        all_ids_unique(b1.leaves) &&
        b0.leaves
        .iter()
        .zip(b1.leaves.iter())
        .all(pair => pair.0.id == pair.1.id) else {
        return false
      }
      let c2 = ChangeSet(source_length=src1.length(), changes=[
        ReplaceRange(
          start=src1.length(),
          delete_len=0,
          inserted=" appended;",
        ),
      ])
      let src2 = c2.apply(src1).unwrap()
      let b2 = b1.advance(extract_word_spans(src2, "entry")[:], c2, allocate=leaf => {
        pool.allocate(leaf)
      })
      b2.leaves.length() == b1.leaves.length() + 1 &&
      all_ids_unique(b2.leaves) &&
      b1.leaves
      .iter()
      .zip(b2.leaves.iter())
      .all(pair => pair.0.id == pair.1.id)
    },
    counterexample_context=tc => "src0=\{tc.words.join("; ")};",
  )
}

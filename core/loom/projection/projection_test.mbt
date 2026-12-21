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
impl @cqc.Arbitrary for LeafEditCase with fn arbitrary(size, rs) {
  let count = @cqc.int_range(2, 6, inclusive=true).run(size, rs)
  let vocab = ["alpha", "beta", "gamma", "delta", "item", "entry"]
  let words : Array[String] = []
  for _ in 0..<count {
    words.push(@cqc.elements(vocab).run(size, rs))
  }
  let insert_idx = @cqc.int_range(0, count - 1, inclusive=true).run(size, rs)
  let rename_idx = @cqc.int_range(insert_idx, count - 1, inclusive=true).run(
    size, rs,
  )
  let prefix_insert = @cqc.elements(["/* */ ", "   ", "// 1\n", "/* 123 */ "]).run(
    size, rs,
  )
  let multi_edit = @cqc.elements([true, false]).run(size, rs)
  { words, insert_idx, rename_idx, prefix_insert, multi_edit }
}

///|
impl @shrink.Shrink for LeafEditCase with fn shrink(self) {
  let out : Array[LeafEditCase] = []
  if self.words.length() > 2 {
    let next_len = self.words.length() - 1
    let next_insert = if self.insert_idx >= next_len {
      next_len - 1
    } else {
      self.insert_idx
    }
    let next_rename = if self.rename_idx >= next_len {
      next_len - 1
    } else {
      self.rename_idx
    }
    out.push({
      ..self,
      words: self.words[:next_len].to_owned(),
      insert_idx: next_insert,
      rename_idx: next_rename,
    })
  }
  if self.multi_edit {
    out.push({ ..self, multi_edit: false })
  }
  out.iter()
}

///|
fn extract_word_spans(
  src : String,
  key : String,
) -> Array[@projection.LeafSpan] raise {
  let spans : Array[@projection.LeafSpan] = []
  let len = src.length()
  let mut i = 0
  while i < len {
    let c = src.code_unit_at(i).to_int()
    if (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) {
      let start = i
      while i < len {
        let ch = src.code_unit_at(i).to_int()
        if (ch >= 0x61 && ch <= 0x7A) || (ch >= 0x41 && ch <= 0x5A) {
          i += 1
        } else {
          break
        }
      }
      spans.push(@projection.LeafSpan(range=make_range(start, i), key~))
    } else {
      i += 1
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
  @qc.quick_check_fn_error(fn(tc : LeafEditCase) raise {
    let src0 = tc.words.join(" ")
    let spans0 = extract_word_spans(src0, "item")
    let initial_leaves : Array[@projection.IdentifiedLeaf[String]] = []
    for i in 0..<spans0.length() {
      initial_leaves.push(
        @projection.IdentifiedLeaf(
          range=spans0[i].range,
          key="item",
          id="item#" + i.to_string(),
        ),
      )
    }
    let baseline = @projection.IdentityBaseline(initial_leaves[:])
    let seeded_pool = @projection.StringIdPool(
      format=fn(key, idx) { key + "#" + idx.to_string() },
      baseline~,
    )
    let ins_span = spans0[tc.insert_idx].range
    let ren_span = spans0[tc.rename_idx].range
    let changes_arr : Array[@text_change.TextChange] = if tc.multi_edit &&
      tc.insert_idx < tc.rename_idx {
      [
        @text_change.ReplaceRange(
          start=ins_span.start.value,
          delete_len=0,
          inserted="fresh ",
        ),
        @text_change.ReplaceRange(
          start=ren_span.start.value,
          delete_len=ren_span.end.value - ren_span.start.value,
          inserted="omega",
        ),
      ]
    } else {
      [
        @text_change.ReplaceRange(
          start=ins_span.start.value,
          delete_len=0,
          inserted="fresh ",
        ),
      ]
    }
    let cs = @text_change.ChangeSet(
      source_length=src0.length(),
      changes=changes_arr,
    )
    let src1 = cs.apply(src0).unwrap()
    let spans1 = extract_word_spans(src1, "item")
    let aligned = baseline.realign(spans1[:], cs, allocate=leaf => {
      seeded_pool.allocate(leaf)
    })
    let mut ok = aligned.length() == spans1.length() && all_ids_unique(aligned)
    for i in 0..<tc.insert_idx {
      if aligned[i].id != initial_leaves[i].id {
        ok = false
      }
    }
    let fresh_id = aligned[tc.insert_idx].id
    for leaf in initial_leaves {
      if leaf.id == fresh_id {
        ok = false
      }
    }
    for i in tc.insert_idx..<initial_leaves.length() {
      if aligned[i + 1].id != initial_leaves[i].id {
        ok = false
      }
    }
    @qc.property(ok)
    |> @qc.classify(
      tc.multi_edit && tc.insert_idx < tc.rename_idx,
      "multi-edit",
    )
    |> @qc.classify(tc.insert_idx == 0, "insert-at-start")
  })
}

///|
test "property: IdentityBaseline::from_leaves and advance preserve IDs across shifted and cumulative edits" {
  @qc.quick_check_fn_error(fn(tc : LeafEditCase) raise {
    let pool = @projection.StringIdPool(format=fn(key, idx) {
      key + ":" + idx.to_string()
    })
    let src0 = tc.words.join("; ") + ";"
    let spans0 = extract_word_spans(src0, "entry")
    let b0 = @projection.IdentityBaseline::from_leaves(spans0[:], allocate=leaf => {
      pool.allocate(leaf)
    })
    let c1 = @text_change.ChangeSet(source_length=src0.length(), changes=[
      @text_change.ReplaceRange(
        start=0,
        delete_len=0,
        inserted=tc.prefix_insert,
      ),
    ])
    let src1 = c1.apply(src0).unwrap()
    let spans1 = extract_word_spans(src1, "entry")
    let b1 = b0.advance(spans1[:], c1, allocate=leaf => pool.allocate(leaf))
    let mut ok = b1.leaves.length() == b0.leaves.length() &&
      all_ids_unique(b1.leaves)
    for i in 0..<b0.leaves.length() {
      if b1.leaves[i].id != b0.leaves[i].id {
        ok = false
      }
    }
    let c2 = @text_change.ChangeSet(source_length=src1.length(), changes=[
      @text_change.ReplaceRange(
        start=src1.length(),
        delete_len=0,
        inserted=" appended;",
      ),
    ])
    let src2 = c2.apply(src1).unwrap()
    let spans2 = extract_word_spans(src2, "entry")
    let b2 = b1.advance(spans2[:], c2, allocate=leaf => pool.allocate(leaf))
    if b2.leaves.length() != b1.leaves.length() + 1 ||
      !all_ids_unique(b2.leaves) {
      ok = false
    }
    for i in 0..<b1.leaves.length() {
      if b2.leaves[i].id != b1.leaves[i].id {
        ok = false
      }
    }
    @qc.property(ok)
  })
}

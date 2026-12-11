fn make_range(start : Int, end : Int) -> @diagnostic.TextRange raise {
  @diagnostic.TextRange::from_offsets(start, end)
}

test "realign preserves IDs across single and multi-edit ChangeSets" {
  let src0 = "alpha beta gamma"
  let initial_leaves : Array[@projection.IdentifiedLeaf[String]] = [
    @projection.IdentifiedLeaf(range=make_range(0, 5), key="item", id="item#0"),
    @projection.IdentifiedLeaf(range=make_range(6, 10), key="item", id="item#1"),
    @projection.IdentifiedLeaf(
      range=make_range(11, 16),
      key="item",
      id="item#2",
    ),
  ]
  let baseline = @projection.IdentityBaseline(initial_leaves[:])
  let seeded_pool = @projection.StringIdPool(
    format=fn(key, idx) { key + "#" + idx.to_string() },
    baseline~,
  )

  // Insert "delta " before "beta" and rename "gamma" -> "omega" in one ChangeSet.
  let changes = @text_change.ChangeSet(
    source_length=src0.length(),
    changes=[
      @text_change.ReplaceRange(start=6, delete_len=0, inserted="delta "),
      @text_change.ReplaceRange(start=11, delete_len=5, inserted="omega"),
    ],
  )
  let src1 = changes.apply(src0).unwrap()
  assert_eq(src1, "alpha delta beta omega")

  let leaves1 : Array[@projection.LeafSpan] = [
    @projection.LeafSpan(range=make_range(0, 5), key="item"),
    @projection.LeafSpan(range=make_range(6, 11), key="item"),
    @projection.LeafSpan(range=make_range(12, 16), key="item"),
    @projection.LeafSpan(range=make_range(17, 22), key="item"),
  ]
  let aligned = baseline.realign(
    leaves1[:],
    changes,
    allocate=leaf => seeded_pool.allocate(leaf),
  )
  assert_eq(aligned.length(), 4)
  assert_eq(aligned[0].id, "item#0") // alpha preserved
  assert_eq(aligned[1].id, "item#3") // delta newly allocated without collision
  assert_eq(aligned[2].id, "item#1") // beta preserved across shift
  assert_eq(aligned[3].id, "item#2") // omega preserved in-place
}

test "IdentityBaseline::from_leaves and advance preserve IDs across cumulative edit" {
  let pool = @projection.StringIdPool(
    format=fn(key, idx) { key + ":" + idx.to_string() },
  )
  let src0 = "a=1; b=2;"
  let b0 = @projection.IdentityBaseline::from_leaves(
    [
      @projection.LeafSpan(range=make_range(0, 3), key="entry"),
      @projection.LeafSpan(range=make_range(5, 8), key="entry"),
    ][:],
    allocate=leaf => pool.allocate(leaf),
  )
  assert_eq(b0.leaves[0].id, "entry:0")
  assert_eq(b0.leaves[1].id, "entry:1")

  // Cumulative edit inserting "/* */ " at offset 0 shifts both entries right by 6 code units.
  let c = @text_change.ChangeSet(
    source_length=src0.length(),
    changes=[@text_change.ReplaceRange(start=0, delete_len=0, inserted="/* */ ")],
  )
  let src2 = c.apply(src0).unwrap()
  assert_eq(src2, "/* */ a=1; b=2;")

  let b2 = b0.advance(
    [
      @projection.LeafSpan(range=make_range(6, 9), key="entry"),
      @projection.LeafSpan(range=make_range(11, 14), key="entry"),
    ][:],
    c,
    allocate=leaf => pool.allocate(leaf),
  )
  assert_eq(b2.leaves[0].id, "entry:0")
  assert_eq(b2.leaves[1].id, "entry:1")
}

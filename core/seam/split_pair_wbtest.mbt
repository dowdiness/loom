///|
/// The two code-unit halves of a one-emoji string, each as a one-unit view.
fn emoji_halves(emoji : String) -> (StringView, StringView) {
  (emoji.unsafe_view(start=0, end=1), emoji.unsafe_view(start=1, end=2))
}

///|
test "surrogate halves keep their code unit through copy, equality and hash" {
  let emoji = "😀"
  let (high, low) = emoji_halves(emoji)
  for half in [high, low] {
    let owned = half.to_owned()
    assert_eq(owned.length(), 1)
    assert_eq(owned.code_unit_at(0), half.code_unit_at(0))
    assert_true(owned[:] == half)
    assert_eq(string_hash(owned), string_hash(half))
    assert_eq(Hash::hash(owned[:]), Hash::hash(half))
  }
  assert_false(high == low)
  assert_true(high.to_owned() + low.to_owned() == emoji)
}

///|
test "tokens holding surrogate halves rebuild the source text" {
  let emoji = "😀"
  let (high, low) = emoji_halves(emoji)
  let interner = TokenInterner()
  for interning in ([Disabled, Tokens(interner)] : Array[Interning]) {
    let builder = TreeBuilder(RawKind(0), interning~)
    builder.token(RawKind(1), high)
    builder.token(RawKind(1), low)
    let node = builder.finish()
    assert_eq(node.text_len(), 2)
    assert_true(node.text() == emoji)
    assert_eq(node.tokens().map(t => t.text_len()).collect(), [1, 1])
    // Copying a tree detaches tokens from the source; halves must survive it.
    let copier = TreeBuilder(RawKind(0), interning~)
    copier.reuse_node(node)
    assert_true(copier.finish().text() == emoji)
  }
}

///|
test "TokenInterner tells the halves of different emoji apart" {
  let interner = TokenInterner()
  let kind = RawKind(1)
  let (grin_high, grin_low) = emoji_halves("😀")
  let (beam_high, beam_low) = emoji_halves("😁")
  let (rofl_high, rofl_low) = emoji_halves("🤣")
  // U+1F600 and U+1F601 share their leading surrogate, so that half is one token.
  assert_true(
    physical_equal(
      interner.intern(kind, grin_high),
      interner.intern(kind, beam_high),
    ),
  )
  for half in [grin_low, beam_low, rofl_high, rofl_low] {
    let token = interner.intern(kind, half)
    assert_eq(token.text().code_unit_at(0), half.code_unit_at(0))
    assert_eq(token.text_len(), 1)
  }
  assert_eq(interner.size(), 5)
}

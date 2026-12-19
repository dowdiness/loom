///|
test "TokenInterner: same (kind, text) returns same token" {
  let interner = TokenInterner()
  let k = RawKind(1)
  let t1 = interner.intern(k, "x")
  let t2 = interner.intern(k, "x")
  inspect(t1 == t2, content="true")
}

///|
test "TokenInterner: different text returns different tokens" {
  let interner = TokenInterner()
  let k = RawKind(1)
  let a = interner.intern(k, "x")
  let b = interner.intern(k, "y")
  inspect(a == b, content="false")
}

///|
test "TokenInterner: different kind returns different tokens" {
  let interner = TokenInterner()
  let a = interner.intern(RawKind(1), "x")
  let b = interner.intern(RawKind(2), "x")
  inspect(a == b, content="false")
}

///|
test "TokenInterner: size counts distinct pairs only" {
  let interner = TokenInterner()
  let k = RawKind(1)
  let _ = interner.intern(k, "x")
  let _ = interner.intern(k, "x") // duplicate — no size increase
  let _ = interner.intern(k, "y")
  inspect(interner.size(), content="2")
}

///|
test "TokenInterner: clear resets size to zero" {
  let interner = TokenInterner()
  let _ = interner.intern(RawKind(1), "x")
  inspect(interner.size(), content="1")
  interner.clear()
  inspect(interner.size(), content="0")
}

///|
test "TokenInterner: intern result matches CstToken::new structurally" {
  let interner = TokenInterner()
  let k = RawKind(7)
  let text = "lambda"
  let interned = interner.intern(k, text)
  let direct = CstToken::CstToken(k, text)
  inspect(interned == direct, content="true")
}

///|
test "TokenInterner: source-backed view is copied into canonical token" {
  let interner = TokenInterner()
  let source = "alpha beta"
  let token = interner.intern(RawKind(7), source[6:10])
  inspect(token.text(), content="beta")
  inspect(physical_equal(token.source, source), content="false")
}

///|
test "TokenInterner: intern works correctly after clear" {
  let interner = TokenInterner()
  let k = RawKind(1)
  let _ = interner.intern(k, "x")
  interner.clear()
  let _ = interner.intern(k, "x")
  inspect(interner.size(), content="1")
}

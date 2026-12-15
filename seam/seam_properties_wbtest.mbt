///|
// TODO: Drop this local shim once moonbitlang/quickcheck exposes a
// non-deprecated Debug-based function-property runner.
fn[A : @coreqc.Arbitrary + @shrink.Shrink + Debug, P : @qc.Testable] quick_check_debug(
  f : (A) -> P,
) -> Unit raise Failure {
  @qc.quick_check(@qc.Arrow(f))
}

///|
/// Generate deterministic token kinds and texts from a seed.
fn token_specs(seed : Int32, count_raw : Int32) -> Array[(RawKind, String)] {
  let texts = ["x", "y", "0", "1", "(", ")"]
  let count = count_raw.abs() % 8
  let tokens : Array[(RawKind, String)] = []
  let mut s = seed
  for _ in 0..<count {
    s = s * 1103515245 + 12345
    let kind = RawKind(s.abs() % 8 + 1)
    let text = texts[s.abs() % texts.length()]
    tokens.push((kind, text))
  }
  tokens
}

///|
test "property: TreeBuilder hash is deterministic" {
  quick_check_debug(fn(input : (Int32, Int32)) -> Bool {
    let (seed, count) = input
    let tokens = token_specs(seed, count)
    let root1 = try! build_test_tree(RawKind(0), builder => {
      for pair in tokens {
        builder.token(pair.0, pair.1)
      }
    })
    let root2 = try! build_test_tree(RawKind(0), builder => {
      for pair in tokens {
        builder.token(pair.0, pair.1)
      }
    })
    root1.hash == root2.hash
  })
}

///|
test "property: TreeBuilder preserves total text length" {
  quick_check_debug(fn(input : (Int32, Int32)) -> Bool {
    let (seed, count) = input
    let tokens = token_specs(seed, count)
    let expected = tokens.fold(init=0, fn(acc, pair) { acc + pair.1.length() })
    let root = try! build_test_tree(RawKind(0), builder => {
      for pair in tokens {
        builder.token(pair.0, pair.1)
      }
    })
    root.text_len == expected
  })
}

///|
/// Build a CST with two nested child nodes (each holding some tokens) and
/// verify that the resulting SyntaxNode children have contiguous, monotonic
/// offsets that partition the root span.
test "property: SyntaxNode child offsets are contiguous" {
  quick_check_debug(fn(input : (Int32, Int32)) -> Bool {
    let (count1_raw, count2_raw) = input
    let count1 = count1_raw.abs() % 4 + 1
    let count2 = count2_raw.abs() % 4 + 1
    let cst = try! build_test_tree(RawKind(0), builder => {
      builder.start_node(RawKind(1))
      for _ in 0..<count1 {
        builder.token(RawKind(2), "x")
      }
      builder.finish_node()
      builder.start_node(RawKind(1))
      for _ in 0..<count2 {
        builder.token(RawKind(2), "y")
      }
      builder.finish_node()
    })
    let root = SyntaxNode::from_cst(cst)
    let children = root.children()
    let (final_cursor, all_ok) = children.fold(init=(root.start(), true), (
      acc,
      child,
    ) => {
      let (cursor, ok) = acc
      (child.end(), ok && child.start() == cursor)
    })
    all_ok && root.end() == final_cursor
  })
}

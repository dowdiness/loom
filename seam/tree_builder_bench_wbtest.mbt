// tree_builder_bench_wbtest.mbt — Benchmarks for TreeBuilder across Interning::Disabled,
// Interning::Tokens, and Interning::Full on fresh streams and reuse_node variants.
//
// Run: cd seam && moon bench --release

///|
let event_bench_policy : CstMetadataPolicy = CstMetadataPolicy::new(
  [RawKind(11)],
  error_kind=Some(RawKind(99)),
  incomplete_kind=Some(RawKind(98)),
)

///|
/// Drive a TreeBuilder with `node_count` nodes of `tokens_per_node` tokens.
fn drive_fresh_stream(
  builder : TreeBuilder,
  node_count : Int32,
  tokens_per_node : Int32,
) -> CstNode raise TreeBuilderError {
  for _ in 0..<node_count {
    builder.start_node(RawKind(21))
    for j in 0..<tokens_per_node {
      builder.token(RawKind(9), "tok" + j.to_string())
    }
    builder.finish_node()
  }
  builder.finish()
}

///|
/// Build a reusable subtree: a node with N tokens.
fn make_reuse_subtree(size : Int32) -> CstNode raise Failure {
  let children : Array[CstElement] = Array(capacity=size)
  for i = 0; i < size; i = i + 1 {
    children.push(
      CstElement::Token(CstToken::CstToken(RawKind(9), "tok" + i.to_string())),
    )
  }
  CstNode::new(RawKind(21), children, policy=event_bench_policy)
}

///|
/// Drive a TreeBuilder reusing `subtree` N times.
fn drive_reuse_stream(
  builder : TreeBuilder,
  subtree : CstNode,
  reuse_count : Int32,
) -> CstNode raise TreeBuilderError {
  for _ in 0..<reuse_count {
    builder.reuse_node(subtree)
  }
  builder.finish()
}

///|
test "bench: TreeBuilder (Disabled) fresh stream" (b : @bench.T) {
  let root_kind = RawKind(20)
  b.bench(fn() {
    let builder = TreeBuilder(root_kind, policy=event_bench_policy)
    let tree = try! drive_fresh_stream(builder, 50, 100)
    b.keep(tree)
  })
}

///|
test "bench: TreeBuilder (Tokens) fresh stream" (b : @bench.T) {
  let root_kind = RawKind(20)
  b.bench(fn() {
    let builder = TreeBuilder(
      root_kind,
      policy=event_bench_policy,
      interning=Tokens(Interner::new()),
    )
    let tree = try! drive_fresh_stream(builder, 50, 100)
    b.keep(tree)
  })
}

///|
test "bench: TreeBuilder (Full) fresh stream" (b : @bench.T) {
  let root_kind = RawKind(20)
  b.bench(fn() {
    let builder = TreeBuilder(
      root_kind,
      policy=event_bench_policy,
      interning=Full(Interner::new(), NodeInterner::new()),
    )
    let tree = try! drive_fresh_stream(builder, 50, 100)
    b.keep(tree)
  })
}

///|
test "bench: TreeBuilder (Disabled) with reuse_node" (b : @bench.T) {
  let subtree = make_reuse_subtree(100)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let builder = TreeBuilder(root_kind, policy=event_bench_policy)
    let tree = try! drive_reuse_stream(builder, subtree, 50)
    b.keep(tree)
  })
}

///|
test "bench: TreeBuilder (Tokens) with reuse_node" (b : @bench.T) {
  let subtree = make_reuse_subtree(100)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let builder = TreeBuilder(
      root_kind,
      policy=event_bench_policy,
      interning=Tokens(Interner::new()),
    )
    let tree = try! drive_reuse_stream(builder, subtree, 50)
    b.keep(tree)
  })
}

///|
test "bench: TreeBuilder (Full) with reuse_node" (b : @bench.T) {
  let subtree = make_reuse_subtree(100)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let builder = TreeBuilder(
      root_kind,
      policy=event_bench_policy,
      interning=Full(Interner::new(), NodeInterner::new()),
    )
    let tree = try! drive_reuse_stream(builder, subtree, 50)
    b.keep(tree)
  })
}

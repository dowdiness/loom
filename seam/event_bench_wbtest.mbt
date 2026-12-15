// event_bench_wbtest.mbt — Benchmarks for build_tree across Interning::Disabled,
// Interning::Tokens, and Interning::Full on fresh streams and ReuseNode variants.
//
// Run: cd seam && moon bench --release

///|
let event_bench_policy : CstMetadataPolicy = CstMetadataPolicy::new(
  [RawKind(11)],
  error_kind=Some(RawKind(99)),
  incomplete_kind=Some(RawKind(98)),
)

///|
/// Build a fresh event array with `node_count` nodes of `tokens_per_node` tokens.
fn make_fresh_stream_events(
  node_count : Int32,
  tokens_per_node : Int32,
) -> Array[ParseEvent] {
  let events : Array[ParseEvent] = []
  for _ in 0..<node_count {
    events.push(ParseEvent::StartNode(RawKind(21)))
    for j in 0..<tokens_per_node {
      events.push(ParseEvent::Token(RawKind(9), "tok" + j.to_string()))
    }
    events.push(ParseEvent::FinishNode)
  }
  events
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
/// Build events that reuse a subtree N times within a root.
fn make_reuse_events(
  subtree : CstNode,
  reuse_count : Int32,
) -> Array[ParseEvent] {
  let events : Array[ParseEvent] = []
  for i = 0; i < reuse_count; i = i + 1 {
    events.push(ParseEvent::ReuseNode(subtree))
    let _ = i
  }
  events
}

///|
test "bench: build_tree (Disabled) fresh stream" (b : @bench.T) {
  let events = make_fresh_stream_events(50, 100)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! build_tree(events, root_kind, policy=event_bench_policy)
    b.keep(tree)
  })
}

///|
test "bench: build_tree (Tokens) fresh stream" (b : @bench.T) {
  let events = make_fresh_stream_events(50, 100)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! build_tree(
      events,
      root_kind,
      policy=event_bench_policy,
      interning=Tokens(Interner::new()),
    )
    b.keep(tree)
  })
}

///|
test "bench: build_tree (Full) fresh stream" (b : @bench.T) {
  let events = make_fresh_stream_events(50, 100)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! build_tree(
      events,
      root_kind,
      policy=event_bench_policy,
      interning=Full(Interner::new(), NodeInterner::new()),
    )
    b.keep(tree)
  })
}

///|
test "bench: build_tree (Disabled) with ReuseNode" (b : @bench.T) {
  let subtree = make_reuse_subtree(100)
  let events = make_reuse_events(subtree, 50)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! build_tree(events, root_kind, policy=event_bench_policy)
    b.keep(tree)
  })
}

///|
test "bench: build_tree (Tokens) with ReuseNode" (b : @bench.T) {
  let subtree = make_reuse_subtree(100)
  let events = make_reuse_events(subtree, 50)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! build_tree(
      events,
      root_kind,
      policy=event_bench_policy,
      interning=Tokens(Interner::new()),
    )
    b.keep(tree)
  })
}

///|
test "bench: build_tree (Full) with ReuseNode" (b : @bench.T) {
  let subtree = make_reuse_subtree(100)
  let events = make_reuse_events(subtree, 50)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! build_tree(
      events,
      root_kind,
      policy=event_bench_policy,
      interning=Full(Interner::new(), NodeInterner::new()),
    )
    b.keep(tree)
  })
}

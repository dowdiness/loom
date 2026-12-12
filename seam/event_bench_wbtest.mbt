// event_bench_wbtest.mbt — Benchmarks for build_tree, build_tree_interned, and
// build_tree_fully_interned across fresh streams and ReuseNode variants.
//
// Run: cd seam && moon bench --release

///|
let event_bench_policy : CstMetadataPolicy = CstMetadataPolicy::new(
  [RawKind(11)],
  error_kind=Some(RawKind(99)),
  incomplete_kind=Some(RawKind(98)),
)

///|
/// Build a fresh EventBuffer with `node_count` nodes of `tokens_per_node` tokens.
fn make_fresh_stream_buffer(
  node_count : Int32,
  tokens_per_node : Int32,
) -> EventBuffer {
  let buf = EventBuffer::new()
  for _ in 0..<node_count {
    buf.push(ParseEvent::StartNode(RawKind(21)))
    for j in 0..<tokens_per_node {
      buf.push(ParseEvent::Token(RawKind(9), "tok" + j.to_string()))
    }
    buf.push(ParseEvent::FinishNode)
  }
  buf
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
fn make_reuse_source(size : Int32, reuse_count : Int32) -> String {
  let mut segment = ""
  for i = 0; i < size; i = i + 1 {
    segment = segment + "tok" + i.to_string()
  }
  let mut source = ""
  for i = 0; i < reuse_count; i = i + 1 {
    source = source + segment
    let _ = i
  }
  source
}

///|
fn make_reuse_at_buffer(
  subtree : CstNode,
  source : String,
  reuse_count : Int32,
) -> EventBuffer {
  let buf = EventBuffer::new()
  let mut offset = 0
  for i = 0; i < reuse_count; i = i + 1 {
    buf.push_parser_reuse_node_rebased(subtree, source, offset)
    offset = offset + subtree.text_len
    let _ = i
  }
  buf
}

///|
fn make_reuse_at_unchecked_buffer(
  subtree : CstNode,
  source : String,
  reuse_count : Int32,
) -> EventBuffer {
  let buf = EventBuffer::new()
  let mut offset = 0
  for i = 0; i < reuse_count; i = i + 1 {
    buf.push_parser_reuse_node_rebased_unchecked(subtree, source, offset)
    offset = offset + subtree.text_len
    let _ = i
  }
  buf
}

///|
test "bench: EventBuffer::build_tree fresh stream" (b : @bench.T) {
  let buf = make_fresh_stream_buffer(50, 100)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! buf.build_tree(root_kind, policy=event_bench_policy)
    b.keep(tree)
  })
}

///|
test "bench: EventBuffer::build_tree_interned fresh stream" (b : @bench.T) {
  let buf = make_fresh_stream_buffer(50, 100)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! buf.build_tree_interned(
      root_kind,
      Interner::new(),
      policy=event_bench_policy,
    )
    b.keep(tree)
  })
}

///|
test "bench: EventBuffer::build_tree_fully_interned fresh stream" (b : @bench.T) {
  let buf = make_fresh_stream_buffer(50, 100)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! buf.build_tree_fully_interned(
      root_kind,
      Interner::new(),
      NodeInterner::new(),
      policy=event_bench_policy,
    )
    b.keep(tree)
  })
}

///|
test "bench: build_tree with ReuseNode (rebuild_subtree)" (b : @bench.T) {
  let subtree = make_reuse_subtree(100)
  let events = make_reuse_events(subtree, 50)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! build_tree(events, root_kind, policy=event_bench_policy)
    b.keep(tree)
  })
}

///|
test "bench: build_tree_interned with ReuseNode (re_intern_tokens_only)" (
  b : @bench.T,
) {
  let subtree = make_reuse_subtree(100)
  let events = make_reuse_events(subtree, 50)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! build_tree_interned(
      events,
      root_kind,
      Interner::new(),
      policy=event_bench_policy,
    )
    b.keep(tree)
  })
}

///|
test "bench: build_tree_fully_interned with ReuseNode (re_intern_subtree)" (
  b : @bench.T,
) {
  let subtree = make_reuse_subtree(100)
  let events = make_reuse_events(subtree, 50)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! build_tree_fully_interned(
      events,
      root_kind,
      Interner::new(),
      NodeInterner::new(),
      policy=event_bench_policy,
    )
    b.keep(tree)
  })
}

///|
test "bench: EventBuffer push_parser_reuse_node_rebased (matching source rebase)" (
  b : @bench.T,
) {
  let subtree = make_reuse_subtree(100)
  let reuse_count = 50
  let source = make_reuse_source(100, reuse_count)
  let buf = make_reuse_at_buffer(subtree, source, reuse_count)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! buf.build_tree(root_kind, policy=event_bench_policy)
    b.keep(tree)
  })
}

///|
test "bench: EventBuffer push_parser_reuse_node_rebased_unchecked (validated source rebase)" (
  b : @bench.T,
) {
  let subtree = make_reuse_subtree(100)
  let reuse_count = 50
  let source = make_reuse_source(100, reuse_count)
  let buf = make_reuse_at_unchecked_buffer(subtree, source, reuse_count)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! buf.build_tree(root_kind, policy=event_bench_policy)
    b.keep(tree)
  })
}

///|
test "bench: EventBuffer::build_tree_interned with rebased reuse" (b : @bench.T) {
  let subtree = make_reuse_subtree(100)
  let reuse_count = 50
  let source = make_reuse_source(100, reuse_count)
  let buf = make_reuse_at_buffer(subtree, source, reuse_count)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! buf.build_tree_interned(
      root_kind,
      Interner::new(),
      policy=event_bench_policy,
    )
    b.keep(tree)
  })
}

///|
test "bench: EventBuffer::build_tree_fully_interned with rebased reuse" (
  b : @bench.T,
) {
  let subtree = make_reuse_subtree(100)
  let reuse_count = 50
  let source = make_reuse_source(100, reuse_count)
  let buf = make_reuse_at_buffer(subtree, source, reuse_count)
  let root_kind = RawKind(20)
  b.bench(fn() {
    let tree = try! buf.build_tree_fully_interned(
      root_kind,
      Interner::new(),
      NodeInterner::new(),
      policy=event_bench_policy,
    )
    b.keep(tree)
  })
}

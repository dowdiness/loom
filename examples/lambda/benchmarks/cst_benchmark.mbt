// Focused microbenchmarks for CST construction, equality/hash fast paths,
// and token interning (baseline for future node-interning evaluation).
// Run with: moon bench --package dowdiness/loom/benchmarks --release

///|
fn cst_benchmark_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-benchmarks-cst")
}

///|
let cst_benchmark_policy : @seam.CstMetadataPolicy = @seam.CstMetadataPolicy::unclassified()

///|
fn make_ident_token(text : String) -> @seam.CstToken {
  @seam.CstToken::CstToken(@seam.RawKind(9), text)
}

///|
fn make_flat_ident_node(count : Int32) -> @seam.CstNode {
  let children : Array[@seam.CstElement] = []
  for i = 0; i < count; i = i + 1 {
    children.push(
      @seam.CstElement::Token(make_ident_token("x" + i.to_string())),
    )
  }
  try! @seam.CstNode::new_unclassified(@seam.RawKind(20), children)
}

///|
/// Benchmark: CstToken constructor (includes token hash computation).
test "concrete-syntax-tree - token constructor" (b : @bench.T) {
  b.bench(fn() {
    let t = make_ident_token("identifier_123")
    b.keep(t)
  })
}

///|
/// Benchmark: CstNode constructor over prebuilt children (hash fold cost).
test "concrete-syntax-tree - node constructor from 32 children" (b : @bench.T) {
  let children : Array[@seam.CstElement] = []
  for i = 0; i < 32; i = i + 1 {
    children.push(
      @seam.CstElement::Token(make_ident_token("x" + i.to_string())),
    )
  }
  b.bench(fn() {
    let n = try! @seam.CstNode::new_unclassified(@seam.RawKind(20), children)
    b.keep(n)
  })
}

///|
/// Benchmark: Equality on identical trees (hash check + deep structural walk).
test "concrete-syntax-tree - equality identical 32 children" (b : @bench.T) {
  let left = make_flat_ident_node(32)
  let right = make_flat_ident_node(32)
  b.bench(fn() {
    let same = left == right
    b.keep(same)
  })
}

///|
/// Benchmark: Equality on different trees (hash fast path should fail early).
test "concrete-syntax-tree - equality mismatch hash fast path" (b : @bench.T) {
  let left = make_flat_ident_node(32)
  let children : Array[@seam.CstElement] = []
  for i = 0; i < 32; i = i + 1 {
    let text = if i == 31 { "changed_tail" } else { "x" + i.to_string() }
    children.push(@seam.CstElement::Token(make_ident_token(text)))
  }
  let right = try! @seam.CstNode::new_unclassified(@seam.RawKind(20), children)
  b.bench(fn() {
    let same = left == right
    b.keep(same)
  })
}

// --- Token interning benchmarks ---
// Baseline measurements for token interning overhead and deduplication benefit.
// Used as the reference point before evaluating whether node interning is worthwhile.
//
// SyntaxKind mappings used here:
//   9  = IdentToken     14 = LambdaExpr    19 = IntLiteral
//   10 = IntToken       15 = AppExpr       20 = VarRef
//   11 = WhitespaceToken  16 = BinaryExpr  22 = SourceFile (root)
//   4  = PlusToken

///|
/// Stream "x + 1": BinaryExpr(VarRef(x), +, IntLiteral(1)) under SourceFile root.
fn emit_x_plus_1(builder : @seam.TreeBuilder) -> @seam.CstNode raise {
  builder.start_node(@seam.RawKind(16)) // BinaryExpr
  builder.start_node(@seam.RawKind(20)) // VarRef
  builder.token(@seam.RawKind(9), "x")
  builder.finish_node()
  builder.token(@seam.RawKind(11), " ")
  builder.token(@seam.RawKind(4), "+")
  builder.token(@seam.RawKind(11), " ")
  builder.start_node(@seam.RawKind(19)) // IntLiteral
  builder.token(@seam.RawKind(10), "1")
  builder.finish_node()
  builder.finish_node()
  builder.finish()
}

///|
/// Benchmark: Interner::intern_token - cold miss path (token not yet in table).
/// Measures HashMap insert + one canonical token-text copy + CstToken::new.
test "interner - intern_token cold miss" (b : @bench.T) {
  b.bench(fn() {
    let interner = @seam.Interner::new()
    let t = interner.intern_token(@seam.RawKind(9), "identifier_123")
    b.keep(t)
  })
}

///|
/// Benchmark: Interner::intern_token - warm hit path (token already cached).
/// Measures HashMap lookup only; no token-text copy or CstToken allocation.
test "interner - intern_token warm hit" (b : @bench.T) {
  let interner = @seam.Interner::new()
  let _ = interner.intern_token(@seam.RawKind(9), "identifier_123")
  b.bench(fn() {
    let t = interner.intern_token(@seam.RawKind(9), "identifier_123")
    b.keep(t)
  })
}

///|
/// Benchmark: TreeBuilder on "x + 1" (no interning, records source spans in fresh tokens).
test "TreeBuilder - x + 1" (b : @bench.T) {
  b.bench(fn() {
    let builder = @seam.TreeBuilder(
      @seam.RawKind(22),
      policy=cst_benchmark_policy,
    )
    let tree = try! emit_x_plus_1(builder)
    b.keep(tree)
  })
}

///|
/// Benchmark: TreeBuilder (Tokens) on "x + 1" with a cold interner (first parse).
/// Overhead = warm-hit benchmark + miss cost for each distinct token.
test "TreeBuilder (Tokens) - x + 1, cold interner" (b : @bench.T) {
  b.bench(fn() {
    let interner = @seam.Interner::new()
    let builder = @seam.TreeBuilder(
      @seam.RawKind(22),
      policy=cst_benchmark_policy,
      interning=Tokens(interner),
    )
    let tree = try! emit_x_plus_1(builder)
    b.keep(tree)
  })
}

///|
/// Benchmark: TreeBuilder (Tokens) on "x + 1" with a warm interner (subsequent parses).
/// Models steady-state: all tokens already cached, every token is a hit.
test "TreeBuilder (Tokens) - x + 1, warm interner" (b : @bench.T) {
  let interner = @seam.Interner::new()
  let warmup = @seam.TreeBuilder(
    @seam.RawKind(22),
    policy=cst_benchmark_policy,
    interning=Tokens(interner),
  )
  let _ = try! emit_x_plus_1(warmup)
  b.bench(fn() {
    let builder = @seam.TreeBuilder(
      @seam.RawKind(22),
      policy=cst_benchmark_policy,
      interning=Tokens(interner),
    )
    let tree = try! emit_x_plus_1(builder)
    b.keep(tree)
  })
}

///|
fn emit_repeated_idents(
  builder : @seam.TreeBuilder,
  count : Int32,
) -> @seam.CstNode raise {
  for i = 0; i < count; i = i + 1 {
    builder.token(@seam.RawKind(9), "x")
  }
  builder.finish()
}

///|
/// Benchmark: TreeBuilder with 100 identical ident tokens (100 source-span CstToken::new calls).
/// Upper bound on token-level savings from interning when all tokens are identical.
test "TreeBuilder - 100 identical ident tokens" (b : @bench.T) {
  b.bench(fn() {
    let builder = @seam.TreeBuilder(
      @seam.RawKind(22),
      policy=cst_benchmark_policy,
    )
    let tree = try! emit_repeated_idents(builder, 100)
    b.keep(tree)
  })
}

///|
/// Benchmark: TreeBuilder (Tokens) with 100 identical ident tokens, warm interner.
/// 1 miss + 99 hits; shows maximum deduplication benefit for tokens.
test "TreeBuilder (Tokens) - 100 identical tokens, warm interner" (b : @bench.T) {
  let interner = @seam.Interner::new()
  let warmup = @seam.TreeBuilder(
    @seam.RawKind(22),
    policy=cst_benchmark_policy,
    interning=Tokens(interner),
  )
  let _ = try! emit_repeated_idents(warmup, 100)
  b.bench(fn() {
    let builder = @seam.TreeBuilder(
      @seam.RawKind(22),
      policy=cst_benchmark_policy,
      interning=Tokens(interner),
    )
    let tree = try! emit_repeated_idents(builder, 100)
    b.keep(tree)
  })
}

// --- Node interning benchmarks ---
// Measure overhead and deduplication benefit of NodeInterner (Interning::Full).

///|
/// Stream a nested tree: BinaryExpr(VarRef(x), +, VarRef(x)) — two identical subtrees.
fn emit_x_plus_x(builder : @seam.TreeBuilder) -> @seam.CstNode raise {
  builder.start_node(@seam.RawKind(16)) // BinaryExpr
  builder.start_node(@seam.RawKind(20)) // VarRef
  builder.token(@seam.RawKind(9), "x")
  builder.finish_node()
  builder.token(@seam.RawKind(11), " ")
  builder.token(@seam.RawKind(4), "+")
  builder.token(@seam.RawKind(11), " ")
  builder.start_node(@seam.RawKind(20)) // VarRef
  builder.token(@seam.RawKind(9), "x")
  builder.finish_node()
  builder.finish_node()
  builder.finish()
}

///|
/// Benchmark: TreeBuilder (Full) on "x + x", cold interners (first parse).
test "TreeBuilder (Full) - x + x, cold" (b : @bench.T) {
  b.bench(fn() {
    let interner = @seam.Interner::new()
    let ni = @seam.NodeInterner::new()
    let builder = @seam.TreeBuilder(
      @seam.RawKind(22),
      policy=cst_benchmark_policy,
      interning=Full(interner, ni),
    )
    let tree = try! emit_x_plus_x(builder)
    b.keep(tree)
  })
}

///|
/// Benchmark: TreeBuilder (Full) on "x + x", warm interners (subsequent parses).
/// Both VarRef(x) nodes should hit the NodeInterner on second build.
test "TreeBuilder (Full) - x + x, warm" (b : @bench.T) {
  let interner = @seam.Interner::new()
  let ni = @seam.NodeInterner::new()
  let warmup = @seam.TreeBuilder(
    @seam.RawKind(22),
    policy=cst_benchmark_policy,
    interning=Full(interner, ni),
  )
  let _ = try! emit_x_plus_x(warmup)
  b.bench(fn() {
    let builder = @seam.TreeBuilder(
      @seam.RawKind(22),
      policy=cst_benchmark_policy,
      interning=Full(interner, ni),
    )
    let tree = try! emit_x_plus_x(builder)
    b.keep(tree)
  })
}

///|
/// Benchmark: TreeBuilder (Tokens) on "x + x" for comparison.
test "TreeBuilder (Tokens) - x + x, warm" (b : @bench.T) {
  let interner = @seam.Interner::new()
  let warmup = @seam.TreeBuilder(
    @seam.RawKind(22),
    policy=cst_benchmark_policy,
    interning=Tokens(interner),
  )
  let _ = try! emit_x_plus_x(warmup)
  b.bench(fn() {
    let builder = @seam.TreeBuilder(
      @seam.RawKind(22),
      policy=cst_benchmark_policy,
      interning=Tokens(interner),
    )
    let tree = try! emit_x_plus_x(builder)
    b.keep(tree)
  })
}

///|
/// Benchmark: TreeBuilder (Disabled) on "x + x" for baseline.
test "TreeBuilder (Disabled) - x + x" (b : @bench.T) {
  b.bench(fn() {
    let builder = @seam.TreeBuilder(
      @seam.RawKind(22),
      policy=cst_benchmark_policy,
    )
    let tree = try! emit_x_plus_x(builder)
    b.keep(tree)
  })
}

///|
/// Benchmark: NodeInterner::intern_node cold miss.
test "node_interner - intern_node cold miss" (b : @bench.T) {
  b.bench(fn() {
    let ni = @seam.NodeInterner::new()
    let node = try! @seam.CstNode::new_unclassified(@seam.RawKind(20), [
      @seam.CstElement::Token(make_ident_token("x")),
    ])
    let r = ni.intern_node(node)
    b.keep(r)
  })
}

///|
/// Benchmark: NodeInterner::intern_node warm hit.
test "node_interner - intern_node warm hit" (b : @bench.T) {
  let ni = @seam.NodeInterner::new()
  let node = try! @seam.CstNode::new_unclassified(@seam.RawKind(20), [
    @seam.CstElement::Token(make_ident_token("x")),
  ])
  let _ = ni.intern_node(node)
  b.bench(fn() {
    let node2 = try! @seam.CstNode::new_unclassified(@seam.RawKind(20), [
      @seam.CstElement::Token(make_ident_token("x")),
    ])
    let r = ni.intern_node(node2)
    b.keep(r)
  })
}

///|
/// Benchmark: Full parse_cst end-to-end (global interning always active).
test "parse_cst - end-to-end" (b : @bench.T) {
  b.bench(fn() {
    let result = @lambda.parse_cst(
      cst_benchmark_source_id(),
      "(f, x) => f (f x)",
    )
    b.keep(result)
  })
}

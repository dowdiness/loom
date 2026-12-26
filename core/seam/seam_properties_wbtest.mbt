///|
using @quickcheck {
  trait Arbitrary,
  trait Shrink,
  type Generator,
  check,
  classify,
  elements,
  frequency,
  int_range,
  pure,
}

///|
let prop_root_kind : RawKind = RawKind(100)

///|
#derive(Debug)
priv enum ElemSpec {
  Tok(Int32, String)
  Node(Int32, Array[ElemSpec])
}

///|
impl Shrink for ElemSpec with fn shrink(self) {
  match self {
    Tok(_, _) => Iter::empty()
    Node(k, children) =>
      Shrink::shrink(children).map(cs => ElemSpec::Node(k, cs))
  }
}

///|
#derive(Debug)
priv struct TreeSpec {
  elems : Array[ElemSpec]
  trivia_kinds : Array[Int32]
  error_kind : Int32?
  incomplete_kind : Int32?
}

///|
fn gen_elem_spec(max_depth : Int32) -> Generator[ElemSpec] {
  let texts = elements(["", " ", "x", "ab", "123", ",", "item"])
  let gen_tok = int_range(1, 5, inclusive=true).zip_with(texts, (k, t) => {
    ElemSpec::Tok(k, t)
  })
  if max_depth <= 0 {
    return gen_tok
  }
  let node_kind = int_range(10, 14, inclusive=true)
  let gen_node = int_range(0, 3, inclusive=true).flat_map(n => {
    node_kind.zip_with(gen_elem_spec(max_depth - 1).array_with_size(n), (
      nk,
      children,
    ) => ElemSpec::Node(nk, children))
  })
  frequency([(3U, gen_tok), (2U, gen_node)])
}

///|
impl Arbitrary for TreeSpec with fn arbitrary(size, rs) {
  let gen_count = frequency([
    (1U, pure(0)),
    (2U, int_range(1, 8, inclusive=true)),
    (2U, int_range(9, 20, inclusive=true)),
  ])
  let gen_elems = gen_count
    .zip_with(elements([true, false]), (count, homo) => (count, homo))
    .flat_map(pair => {
      let (count, homo) = pair
      if homo && count > 0 {
        int_range(10, 12, inclusive=true).map(nk => {
          [
            for _ in 0..<count => ElemSpec::Node(nk, [Tok(2, "ab")])
          ]
        })
      } else {
        gen_elem_spec(2).array_with_size(count)
      }
    })
  let gen_policy = elements([[], [1], [1, 4], [4, 1, 1]]).zip_with3(
    elements([(None : Int32?), Some(5), Some(14)]),
    elements([(None : Int32?), Some(4)]),
    (trivia_kinds, error_kind, incomplete_kind) => {
      (trivia_kinds, error_kind, incomplete_kind)
    },
  )
  gen_elems
  .zip_with(gen_policy, (elems, pol) => {
    elems,
    trivia_kinds: pol.0,
    error_kind: pol.1,
    incomplete_kind: pol.2,
  })
  .run(size, rs)
}

///|
impl Shrink for TreeSpec with fn shrink(self) {
  let shrink_elems = Shrink::shrink(self.elems).map(elems => { ..self, elems, })
  let shrink_trivia = if !self.trivia_kinds.is_empty() {
    Iter::singleton({ ..self, trivia_kinds: [], })
  } else {
    Iter::empty()
  }
  shrink_elems.concat(shrink_trivia)
}

///|
fn TreeSpec::policy(self : TreeSpec) -> SyntaxPolicy {
  let trivia = self.trivia_kinds.map(k => RawKind(k))
  SyntaxPolicy(
    trivia_kinds=trivia[:],
    error_kinds=match self.error_kind {
      Some(k) => [RawKind(k)]
      None => []
    },
    incomplete_kind?=self.incomplete_kind.map(k => RawKind(k)),
  )
}

///|
fn emit_elem(builder : TreeBuilder, elem : ElemSpec) -> Unit {
  match elem {
    Tok(k, t) => builder.token(RawKind(k), t)
    Node(k, children) =>
      builder.node(RawKind(k), () => {
        for child in children {
          emit_elem(builder, child)
        }
      })
  }
}

///|
fn emit_spec(builder : TreeBuilder, spec : TreeSpec) -> Unit {
  for elem in spec.elems {
    emit_elem(builder, elem)
  }
}

///|
fn write_elem_text(sb : StringBuilder, elem : ElemSpec) -> Unit {
  match elem {
    Tok(_, t) => sb.write_string(t)
    Node(_, children) =>
      for child in children {
        write_elem_text(sb, child)
      }
  }
}

///|
fn TreeSpec::expected_text(self : TreeSpec) -> String {
  let sb = StringBuilder()
  for elem in self.elems {
    write_elem_text(sb, elem)
  }
  sb.to_string()
}

///|
fn ElemSpec::is_zero_width(self : ElemSpec) -> Bool {
  match self {
    Tok(_, t) => t.is_empty()
    Node(_, children) => children.iter().all(c => c.is_zero_width())
  }
}

///|
fn ElemSpec::depth(self : ElemSpec) -> Int32 {
  match self {
    Tok(_, _) => 0
    Node(_, children) => {
      let mut best = 0
      for child in children {
        let d = child.depth()
        if d > best {
          best = d
        }
      }
      best + 1
    }
  }
}

///|
fn TreeSpec::has_zero_width(self : TreeSpec) -> Bool {
  self.elems.iter().any(e => e.is_zero_width())
}

///|
fn TreeSpec::has_nested_node(self : TreeSpec) -> Bool {
  self.elems.iter().any(e => e.depth() >= 2)
}

///|
fn reference_child_at(node : CstNode, offset : Int32) -> LocatedChild? {
  if offset < 0 || offset >= node.text_len() {
    return None
  }
  let mut cursor = 0
  for index, element in node.elements() {
    let len = element.text_len()
    if len > 0 && offset < cursor + len {
      return Some({ element, index, offset: cursor, })
    }
    cursor += len
  }
  None
}

///|
test "property: TreeBuilder interning modes agree on structure, hash, text_len, and contiguous SyntaxNode offsets" {
  check(
    (spec : TreeSpec) => {
      let policy = spec.policy()
      let b_disabled = TreeBuilder(prop_root_kind, policy~)
      emit_spec(b_disabled, spec)
      let r_disabled = b_disabled.finish()

      let b_tokens = TreeBuilder(
        prop_root_kind,
        policy~,
        interning=Tokens(TokenInterner()),
      )
      emit_spec(b_tokens, spec)
      let r_tokens = b_tokens.finish()

      let b_full = TreeBuilder(
        prop_root_kind,
        policy~,
        interning=Full(TokenInterner(), NodeInterner()),
      )
      emit_spec(b_full, spec)
      let r_full = b_full.finish()

      let expected_text = spec.expected_text()
      guard r_disabled == r_tokens &&
        r_tokens == r_full &&
        r_disabled.hash == r_tokens.hash &&
        r_tokens.hash == r_full.hash &&
        r_disabled.text_len() == expected_text.length() &&
        r_disabled.text() == expected_text &&
        r_disabled.token_count() == r_full.token_count() &&
        r_disabled.contains_error() == r_full.contains_error() else {
        return false
      }

      // Verify SyntaxNode element offsets are contiguous and partition the root span.
      let syn = SyntaxNode(r_disabled)
      let mut cursor = syn.start()
      for elem in syn.elements() {
        guard elem.start() == cursor else { return false }
        cursor = elem.end()
      }
      cursor == syn.end()
    },
    observe=spec => {
      [
        classify(spec.elems.is_empty(), "empty"),
        classify(
          !spec.elems.is_empty() && spec.elems.length() <= 8,
          "small-linear",
        ),
        classify(spec.elems.length() > 8, "large-indexed"),
        classify(spec.has_nested_node(), "nested-depth-2+"),
      ]
    },
    counterexample_context=spec => {
      "elems=\{spec.elems.length()}, text='\{spec.expected_text()}'"
    },
  )
}

///|
test "property: CstNode::child_at matches linear reference across linear, binary-search, and zero-width layouts" {
  check(
    (spec : TreeSpec) => {
      let policy = spec.policy()
      let builder = TreeBuilder(prop_root_kind, policy~)
      emit_spec(builder, spec)
      let root = builder.finish()
      guard root.child_at(-1) == None &&
        root.child_at(root.text_len()) == None &&
        root.child_at(root.text_len() + 5) == None else {
        return false
      }
      for off in 0..<root.text_len() {
        guard root.child_at(off) == reference_child_at(root, off) else {
          return false
        }
      }
      true
    },
    observe=spec => {
      [
        classify(spec.elems.length() > 8, "binary-search-indexed"),
        classify(spec.elems.length() <= 8, "linear-scan"),
        classify(spec.has_zero_width(), "has-zero-width"),
      ]
    },
  )
}

///|
test "property: TreeBuilder::reuse_node shares detached nodes in O(1) and detaches source-sliced nodes" {
  check((spec : TreeSpec) => {
    let policy = spec.policy()
    // 1) Detached node from interned builder is shared by physical_equal in Disabled and Tokens.
    let tok_interner = TokenInterner()
    let init_builder = TreeBuilder(
      prop_root_kind,
      policy~,
      interning=Tokens(tok_interner),
    )
    init_builder.node(RawKind(20), () => emit_spec(init_builder, spec))
    let init_root = init_builder.finish()
    guard init_root.children[0] is CstElement::Node(detached_child) &&
      detached_child.detached else {
      return false
    }

    let plain_builder = TreeBuilder(prop_root_kind, policy~)
    plain_builder.reuse_node(detached_child)
    let plain_reused = plain_builder.finish()
    guard plain_reused.children[0] is CstElement::Node(plain_n) &&
      physical_equal(plain_n, detached_child) else {
      return false
    }

    let tok_builder = TreeBuilder(
      prop_root_kind,
      policy~,
      interning=Tokens(tok_interner),
    )
    tok_builder.reuse_node(detached_child)
    let tok_reused = tok_builder.finish()
    guard tok_reused.children[0] is CstElement::Node(tok_n) &&
      physical_equal(tok_n, detached_child) else {
      return false
    }

    // 2) Source-sliced non-detached node is detached from the old backing string on reuse.
    let expected_text = spec.expected_text()
    let old_source = "prefix \{expected_text} suffix"
    let sliced_tok = CstToken::CstToken(
      RawKind(2),
      old_source[7:7 + expected_text.length()],
    )
    let non_detached = CstNode(
      RawKind(20),
      [CstElement::Token(sliced_tok)],
      policy~,
    )
    let detach_builder = TreeBuilder(
      prop_root_kind,
      policy~,
      interning=Tokens(tok_interner),
    )
    detach_builder.reuse_node(non_detached)
    let detached_root = detach_builder.finish()
    guard detached_root.children[0] is CstElement::Node(n) &&
      !physical_equal(n, non_detached) &&
      n.detached &&
      n.text() == expected_text &&
      n.children[0] is CstElement::Token(t) else {
      return false
    }
    !physical_equal(t.source, old_source)
  })
}

///|
priv suberror PropRollbackFail

///|
test "property: TreeBuilder::node rolls back partial children and frames on error" {
  check((spec : TreeSpec) => {
    let policy = spec.policy()
    let ref_builder = TreeBuilder(prop_root_kind, policy~)
    emit_spec(ref_builder, spec)
    let expected = ref_builder.finish()

    let builder = TreeBuilder(prop_root_kind, policy~)
    emit_spec(builder, spec)
    let mut caught = false
    builder.node(RawKind(77), () => {
      builder.token(RawKind(2), "partial")
      builder.start_node(RawKind(78))
      builder.token(RawKind(3), "nested")
      raise PropRollbackFail
    }) catch {
      PropRollbackFail => caught = true
    }
    let actual = builder.finish()
    caught && actual == expected
  })
}

///|
#derive(Debug)
priv enum SplitItem {
  Sep(String)
  Trivia(String)
  Word(String)
  SepKindNode(String)
  OtherNode(String)
}

///|
impl Shrink for SplitItem

///|
#derive(Debug)
priv struct SplitCase {
  items : Array[SplitItem]
  skip_trivia : Bool
}

///|
impl Arbitrary for SplitCase with fn arbitrary(size, rs) {
  let gen_item = frequency([
    (3U, elements([",", ""]).map(s => SplitItem::Sep(s))),
    (2U, elements([" ", "  "]).map(s => SplitItem::Trivia(s))),
    (3U, elements(["a", "bc"]).map(s => SplitItem::Word(s))),
    (1U, elements(["n", "xy"]).map(s => SplitItem::SepKindNode(s))),
    (2U, elements(["e1", "e2"]).map(s => SplitItem::OtherNode(s))),
  ])
  let gen_items = int_range(0, 10, inclusive=true).flat_map(count => {
    gen_item.array_with_size(count)
  })
  gen_items
  .zip_with(elements([true, false]), (items, skip_trivia) => {
    items,
    skip_trivia,
  })
  .run(size, rs)
}

///|
impl Shrink for SplitCase with fn shrink(self) {
  Shrink::shrink(self.items).map(items => { ..self, items, })
}

///|
test "property: SyntaxNode::split_by partitions direct elements and computes exact group slot spans" {
  let sep_kind = RawKind(3)
  let trivia_kind = RawKind(1)
  let word_kind = RawKind(2)
  let other_node_kind = RawKind(20)
  let policy = SyntaxPolicy(trivia_kinds=[trivia_kind])
  check(
    (tc : SplitCase) => {
      let builder = TreeBuilder(prop_root_kind, policy~)
      let mut expected_sep_count = 0
      for item in tc.items {
        match item {
          Sep(t) => {
            builder.token(sep_kind, t)
            expected_sep_count += 1
          }
          Trivia(t) => builder.token(trivia_kind, t)
          Word(t) => builder.token(word_kind, t)
          SepKindNode(t) =>
            builder.node(sep_kind, () => builder.token(word_kind, t))
          OtherNode(t) =>
            builder.node(other_node_kind, () => builder.token(word_kind, t))
        }
      }
      let root = SyntaxNode(builder.finish())
      let groups = root.split_by(sep_kind, include_trivia=!tc.skip_trivia)
      guard groups.length() == expected_sep_count + 1 else { return false }

      let sep_starts : Array[Int32] = []
      let sep_ends : Array[Int32] = []
      let expected_groups : Array[Array[SyntaxElement]] = [[]]
      for elem in root.elements() {
        match elem {
          SyntaxElement::Token(tok) if tok.kind() == sep_kind => {
            sep_starts.push(tok.start())
            sep_ends.push(tok.end())
            expected_groups.push([])
          }
          SyntaxElement::Token(tok) if tc.skip_trivia &&
            tok.kind() == trivia_kind => ()
          _ => expected_groups[expected_groups.length() - 1].push(elem)
        }
      }
      for i, grp in groups {
        let exp = expected_groups[i]
        guard grp.length() == exp.length() else { return false }
        for j in 0..<exp.length() {
          guard grp[j] == exp[j] else { return false }
        }
        if exp.is_empty() {
          let expected_start = if i == 0 {
            root.start()
          } else {
            sep_ends[i - 1]
          }
          let expected_end = if i < sep_starts.length() {
            sep_starts[i]
          } else {
            root.end()
          }
          guard grp.start == expected_start && grp.end == expected_end else {
            return false
          }
        } else {
          guard grp.start == exp[0].start() &&
            grp.end == exp[exp.length() - 1].end() else {
            return false
          }
        }
      }
      true
    },
    observe=tc => {
      [
        classify(tc.items.is_empty(), "empty-node"),
        classify(tc.items.iter().all(it => !(it is Sep(_))), "no-separator"),
        classify(tc.items.iter().any(it => it is Sep("")), "zero-width-sep"),
        classify(
          tc.items.iter().any(it => it is SepKindNode(_)),
          "sep-kind-node",
        ),
      ]
    },
  )
}

///|
test "property: SyntaxNode Eq/Hash offset congruence, node_at, token_at, tight_span, and ancestors" {
  check((spec : TreeSpec) => {
    let policy = spec.policy()
    let builder = TreeBuilder(prop_root_kind, policy~)
    emit_spec(builder, spec)
    let cst = builder.finish()
    let root = SyntaxNode(cst)

    // 1) Eq & Hash congruence + offset sensitivity
    let root_copy = SyntaxNode(cst)
    let shifted = SyntaxNode(cst, offset=1)
    guard root == root_copy &&
      Hash::hash(root) == Hash::hash(root_copy) &&
      root != shifted else {
      return false
    }

    // 2) text() == concatenation of all_tokens() and length matches span
    let all_tok_text = root
      .tokens()
      .fold(init="", (acc, t) => acc + t.text().to_owned())
    guard root.text() == all_tok_text &&
      root.text().length() == root.end() - root.start() else {
      return false
    }

    // 3) node_at boundary and ancestors chain back to root
    guard root.node_at(-1) is None && root.node_at(root.end()) is None else {
      return false
    }
    if root.end() == 0 {
      guard root.node_at(0) is None else { return false }
    } else {
      for off in 0..<root.end() {
        guard root.node_at(off) is Some(n) && off >= n.start() && off < n.end() else {
          return false
        }
        let chain = n.ancestors().to_array()
        guard !chain.is_empty() &&
          chain[0] == n &&
          chain[chain.length() - 1] == root else {
          return false
        }
      }
    }

    // 4) token_at out-of-range returns None; in-range never returns None
    guard root.token_at(root.end() + 1) is TokenAtOffset::None else {
      return false
    }
    for off in 0..<root.end() {
      match root.token_at(off) {
        TokenAtOffset::None => return false
        TokenAtOffset::Single(t) =>
          if off < t.start() || off > t.end() {
            return false
          }
        TokenAtOffset::Between(left, right) =>
          if left.end() != off || right.start() != off {
            return false
          }
      }
    }

    // 5) tight_span stays within [root.start(), root.end()]
    let (ts, te) = root.tight_span()
    ts >= root.start() && te <= root.end() && ts <= te
  })
}

///|
test "property: CstElement rewrite identity preserves structure and policy, and transform reconstructs text" {
  check((spec : TreeSpec) => {
    let policy = spec.policy()
    let builder = TreeBuilder(prop_root_kind, policy~)
    emit_spec(builder, spec)
    let cst = builder.finish()
    let elem = CstElement::Node(cst)
    let rewritten = elem.rewrite(e => e)
    let rebuilt_text = elem.transform(on_token=t => t.text().to_owned(), on_node=(
      _,
      parts,
    ) => parts.join(""))
    guard rewritten is CstElement::Node(n) && n == cst && n.policy() == policy else {
      return false
    }
    rebuilt_text == spec.expected_text()
  })
}

///|
test "property: SyntaxPolicy normalizes trivia_kinds as a set independent of order and duplicates" {
  check(
    (spec : TreeSpec) => {
      let reversed = spec.trivia_kinds
        .rev()
        .iter()
        .flat_map(k => [RawKind(k), RawKind(k)].iter())
        .collect()
      let p1 = spec.policy()
      let p2 = SyntaxPolicy(
        trivia_kinds=reversed[:],
        error_kinds=match spec.error_kind {
          Some(k) => [RawKind(k)]
          None => []
        },
        incomplete_kind?=spec.incomplete_kind.map(k => RawKind(k)),
      )
      p1 == p2
    },
    observe=spec => [classify(spec.trivia_kinds.length() >= 2, "multi-trivia")],
  )
}

///|
#derive(Debug)
priv struct RangeQuerySpec {
  tree : TreeSpec
  root_offset : Int32
  start : Int32?
  end : Int32?
}

///|
impl Arbitrary for RangeQuerySpec with fn arbitrary(size, rs) {
  let tree : TreeSpec = Arbitrary::arbitrary(size, rs)
  let root_offset = frequency([
    (3U, pure(0)),
    (2U, int_range(1, 50, inclusive=true)),
  ]).run(size, rs)
  let len = tree.expected_text().length()
  let gen_val = frequency([
    (1U, pure(-5)),
    (2U, pure(root_offset)),
    (2U, pure(root_offset + len)),
    (1U, pure(root_offset + len + 1)),
    (4U, int_range(root_offset - 2, root_offset + len + 2, inclusive=true)),
  ])
  let gen_opt = frequency([
    (1U, pure((None : Int32?))),
    (4U, gen_val.map(v => Some(v))),
  ])
  let start = gen_opt.run(size, rs)
  let end = gen_opt.run(size, rs)
  { tree, root_offset, start, end, }
}

///|
impl Shrink for RangeQuerySpec with fn shrink(self) {
  Shrink::shrink(self.tree).map(tree => { ..self, tree, })
}

///|
priv struct RangeTokenCollector {
  tokens : Array[SyntaxToken]
}

///|
impl SyntaxVisitor for RangeTokenCollector with fn visit_token(self, token) {
  self.tokens.push(token)
  WalkControl::Continue
}

///|
test "property: ranged tokens and walk match filtered unbounded tokens" {
  check(
    (q : RangeQuerySpec) => {
      let policy = q.tree.policy()
      let builder = TreeBuilder(prop_root_kind, policy~)
      emit_spec(builder, q.tree)
      let cst = builder.finish()
      let root = SyntaxNode(cst, offset=q.root_offset)

      let expected = if is_empty_range(q.start, q.end) {
        []
      } else {
        root
        .tokens()
        .filter(t => span_intersects_range(t.start(), t.end(), q.start, q.end))
        .collect()
      }
      let via_iter = root.tokens(start?=q.start, end?=q.end).collect()
      let collector = RangeTokenCollector::{ tokens: [], }
      root.walk(collector, start?=q.start, end?=q.end)

      via_iter == expected && collector.tokens == expected
    },
    observe=q => {
      [
        classify(is_empty_range(q.start, q.end), "empty-or-inverted"),
        classify(q.start is None || q.end is None, "half-or-fully-unbounded"),
        classify(q.root_offset > 0, "non-zero-offset"),
        classify(q.tree.elems.length() > 8, "wide-node"),
      ]
    },
  )
}

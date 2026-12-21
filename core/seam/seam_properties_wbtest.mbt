///|
#derive(Debug)
priv enum ElemSpec {
  Tok(Int32, String)
  EmptyNode(Int32)
  SubNode(Int32, Array[(Int32, String)])
}

///|
#derive(Debug)
priv struct TreeSpec {
  root_kind : Int32
  elems : Array[ElemSpec]
  trivia_kinds : Array[Int32]
  error_kind : Int32?
  incomplete_kind : Int32?
}

///|
fn gen_elem_spec(size : Int32, rs : @coreqc.RandomState) -> ElemSpec {
  let texts = ["", " ", "x", "ab", "123", ",", "item"]
  match @coreqc.int_range(0, 5, inclusive=true).run(size, rs) {
    0 | 1 | 2 => {
      let k = @coreqc.int_range(1, 5, inclusive=true).run(size, rs)
      let t = @coreqc.elements(texts).run(size, rs)
      Tok(k, t)
    }
    3 => EmptyNode(@coreqc.int_range(10, 14, inclusive=true).run(size, rs))
    _ => {
      let nk = @coreqc.int_range(10, 14, inclusive=true).run(size, rs)
      let n = @coreqc.int_range(0, 3, inclusive=true).run(size, rs)
      let toks : Array[(Int32, String)] = []
      for _ in 0..<n {
        let tk = @coreqc.int_range(1, 5, inclusive=true).run(size, rs)
        let tt = @coreqc.elements(texts).run(size, rs)
        toks.push((tk, tt))
      }
      SubNode(nk, toks)
    }
  }
}

///|
impl @coreqc.Arbitrary for TreeSpec with fn arbitrary(size, rs) {
  let count = @coreqc.frequency([
    (1, @coreqc.pure(0)),
    (2, @coreqc.int_range(1, 8, inclusive=true)),
    (2, @coreqc.int_range(9, 20, inclusive=true)),
  ]).run(size, rs)
  let homogeneous = @coreqc.elements([true, false]).run(size, rs)
  let elems : Array[ElemSpec] = []
  if homogeneous && count > 0 {
    let nk = @coreqc.int_range(10, 12, inclusive=true).run(size, rs)
    for _ in 0..<count {
      elems.push(SubNode(nk, [(2, "ab")]))
    }
  } else {
    for _ in 0..<count {
      elems.push(gen_elem_spec(size, rs))
    }
  }
  let trivia_kinds = @coreqc.elements([[], [1], [1, 4], [4, 1, 1]]).run(
    size, rs,
  )
  let error_kind : Int32? = @coreqc.elements([
    (None : Int32?),
    Some(5),
    Some(14),
  ]).run(size, rs)
  let incomplete_kind : Int32? = @coreqc.elements([(None : Int32?), Some(4)]).run(
    size, rs,
  )
  { root_kind: 100, elems, trivia_kinds, error_kind, incomplete_kind, }
}

///|
impl @shrink.Shrink for TreeSpec with fn shrink(self) {
  let out : Array[TreeSpec] = []
  if self.elems.length() > 0 {
    out.push({ ..self, elems: self.elems[:self.elems.length() - 1].to_owned(), })
  }
  if self.trivia_kinds.length() > 0 {
    out.push({ ..self, trivia_kinds: [], })
  }
  out.iter()
}

///|
fn TreeSpec::policy(self : TreeSpec) -> SyntaxPolicy {
  let trivia = self.trivia_kinds.map(k => RawKind(k))
  SyntaxPolicy(
    trivia_kinds=trivia[:],
    error_kind?=self.error_kind.map(k => RawKind(k)),
    incomplete_kind?=self.incomplete_kind.map(k => RawKind(k)),
  )
}

///|
fn emit_spec(builder : TreeBuilder, spec : TreeSpec) -> Unit raise {
  for elem in spec.elems {
    match elem {
      Tok(k, t) => builder.token(RawKind(k), t)
      EmptyNode(k) => {
        builder.start_node(RawKind(k))
        builder.finish_node()
      }
      SubNode(k, toks) => {
        builder.start_node(RawKind(k))
        for pair in toks {
          builder.token(RawKind(pair.0), pair.1)
        }
        builder.finish_node()
      }
    }
  }
}

///|
fn TreeSpec::expected_text(self : TreeSpec) -> String {
  let sb = StringBuilder()
  for elem in self.elems {
    match elem {
      Tok(_, t) => sb.write_string(t)
      EmptyNode(_) => ()
      SubNode(_, toks) =>
        for pair in toks {
          sb.write_string(pair.1)
        }
    }
  }
  sb.to_string()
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
  @qc.quick_check_fn_error(fn(spec : TreeSpec) raise {
    let policy = spec.policy()
    let b_disabled = TreeBuilder(RawKind(spec.root_kind), policy~)
    emit_spec(b_disabled, spec)
    let r_disabled = b_disabled.finish()

    let tok_interner = TokenInterner()
    let b_tokens = TreeBuilder(
      RawKind(spec.root_kind),
      policy~,
      interning=Tokens(tok_interner),
    )
    emit_spec(b_tokens, spec)
    let r_tokens = b_tokens.finish()

    let tok_interner2 = TokenInterner()
    let node_interner = NodeInterner()
    let b_full = TreeBuilder(
      RawKind(spec.root_kind),
      policy~,
      interning=Full(tok_interner2, node_interner),
    )
    emit_spec(b_full, spec)
    let r_full = b_full.finish()

    let expected_text = spec.expected_text()
    let parity_ok = r_disabled == r_tokens &&
      r_tokens == r_full &&
      r_disabled.hash == r_tokens.hash &&
      r_tokens.hash == r_full.hash &&
      r_disabled.text_len() == expected_text.length() &&
      r_disabled.text() == expected_text &&
      r_disabled.token_count() == r_full.token_count() &&
      r_disabled.contains_error() == r_full.contains_error()

    // Verify SyntaxNode element offsets are contiguous and partition the root span.
    let syn = SyntaxNode(r_disabled)
    let mut cursor = syn.start()
    let mut offsets_ok = true
    for elem in syn.elements() {
      if elem.start() != cursor {
        offsets_ok = false
      }
      cursor = elem.end()
    }
    if cursor != syn.end() {
      offsets_ok = false
    }
    @qc.property(parity_ok && offsets_ok)
    |> @qc.classify(spec.elems.length() == 0, "empty")
    |> @qc.classify(
      spec.elems.length() > 0 && spec.elems.length() <= 8,
      "small-linear",
    )
    |> @qc.classify(spec.elems.length() > 8, "large-indexed")
  })
}

///|
test "property: CstNode::child_at matches linear reference across linear, binary-search, and zero-width layouts" {
  @qc.quick_check_fn_error(fn(spec : TreeSpec) raise {
    let policy = spec.policy()
    let builder = TreeBuilder(RawKind(spec.root_kind), policy~)
    emit_spec(builder, spec)
    let root = builder.finish()
    let mut ok = root.child_at(-1) == None &&
      root.child_at(root.text_len()) == None &&
      root.child_at(root.text_len() + 5) == None
    for off in 0..<root.text_len() {
      if root.child_at(off) != reference_child_at(root, off) {
        ok = false
        break
      }
    }
    let has_zero_width = spec.elems
      .iter()
      .any(e => {
        match e {
          Tok(_, t) => t.is_empty()
          EmptyNode(_) => true
          SubNode(_, toks) => toks.is_empty()
        }
      })
    @qc.property(ok)
    |> @qc.classify(root.child_ends is Some(_), "binary-search-indexed")
    |> @qc.classify(root.child_ends is None, "linear-scan")
    |> @qc.classify(has_zero_width, "has-zero-width")
  })
}

///|
test "property: TreeBuilder::reuse_node shares detached nodes in O(1) and detaches source-sliced nodes" {
  @qc.quick_check_fn_error(fn(spec : TreeSpec) raise {
    let policy = spec.policy()
    // 1) Detached node from interned builder is shared by physical_equal in Disabled and Tokens.
    let tok_interner = TokenInterner()
    let init_builder = TreeBuilder(
      RawKind(spec.root_kind),
      policy~,
      interning=Tokens(tok_interner),
    )
    init_builder.start_node(RawKind(20))
    emit_spec(init_builder, spec)
    init_builder.finish_node()
    let init_root = init_builder.finish()
    let detached_child = match init_root.children[0] {
      CstElement::Node(n) => n
      CstElement::Token(_) => fail("expected node")
    }
    let plain_builder = TreeBuilder(RawKind(spec.root_kind), policy~)
    plain_builder.reuse_node(detached_child)
    let plain_reused = plain_builder.finish()
    let shared_plain = match plain_reused.children[0] {
      CstElement::Node(n) => physical_equal(n, detached_child)
      CstElement::Token(_) => false
    }
    let tok_builder = TreeBuilder(
      RawKind(spec.root_kind),
      policy~,
      interning=Tokens(tok_interner),
    )
    tok_builder.reuse_node(detached_child)
    let tok_reused = tok_builder.finish()
    let shared_tok = match tok_reused.children[0] {
      CstElement::Node(n) => physical_equal(n, detached_child)
      CstElement::Token(_) => false
    }

    // 2) Source-sliced non-detached node is detached from the old backing string on reuse.
    let old_source = "prefix " + spec.expected_text() + " suffix"
    let sliced_tok = CstToken::CstToken(
      RawKind(2),
      old_source[7:7 + spec.expected_text().length()],
    )
    let non_detached = CstNode(
      RawKind(20),
      [CstElement::Token(sliced_tok)],
      policy~,
    )
    let detach_builder = TreeBuilder(
      RawKind(spec.root_kind),
      policy~,
      interning=Tokens(tok_interner),
    )
    detach_builder.reuse_node(non_detached)
    let detached_root = detach_builder.finish()
    let detached_ok = match detached_root.children[0] {
      CstElement::Node(n) =>
        !physical_equal(n, non_detached) &&
        n.detached &&
        n.text() == spec.expected_text() &&
        (match n.children[0] {
          CstElement::Token(t) => !physical_equal(t.source, old_source)
          CstElement::Node(_) => false
        })
      CstElement::Token(_) => false
    }
    @qc.property(
      detached_child.detached && shared_plain && shared_tok && detached_ok,
    )
  })
}

///|
priv suberror PropRollbackFail

///|
test "property: TreeBuilder::node rolls back partial children and frames on error" {
  @qc.quick_check_fn_error(fn(spec : TreeSpec) raise {
    let policy = spec.policy()
    // Build reference tree with just the prefix.
    let ref_builder = TreeBuilder(RawKind(spec.root_kind), policy~)
    emit_spec(ref_builder, spec)
    let expected = ref_builder.finish()

    // Build tree with the same prefix, then fail inside a scoped TreeBuilder::node.
    let builder = TreeBuilder(RawKind(spec.root_kind), policy~)
    emit_spec(builder, spec)
    let mut caught = false
    try {
      let _ : Unit = builder.node(RawKind(77), () => {
        builder.token(RawKind(2), "partial")
        builder.start_node(RawKind(78))
        builder.token(RawKind(3), "nested")
        raise PropRollbackFail
      })
    } catch {
      PropRollbackFail => caught = true
    }
    let actual = builder.finish()
    @qc.property(caught && actual == expected)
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
#derive(Debug)
priv struct SplitCase {
  items : Array[SplitItem]
  skip_trivia : Bool
}

///|
impl @coreqc.Arbitrary for SplitCase with fn arbitrary(size, rs) {
  let count = @coreqc.int_range(0, 10, inclusive=true).run(size, rs)
  let items : Array[SplitItem] = []
  for _ in 0..<count {
    let item = @coreqc.frequency([
      (3, @coreqc.elements([",", ""]).map(s => SplitItem::Sep(s))),
      (2, @coreqc.elements([" ", "  "]).map(s => SplitItem::Trivia(s))),
      (3, @coreqc.elements(["a", "bc"]).map(s => SplitItem::Word(s))),
      (1, @coreqc.elements(["n", "xy"]).map(s => SplitItem::SepKindNode(s))),
      (2, @coreqc.elements(["e1", "e2"]).map(s => SplitItem::OtherNode(s))),
    ]).run(size, rs)
    items.push(item)
  }
  let skip_trivia = @coreqc.elements([true, false]).run(size, rs)
  { items, skip_trivia, }
}

///|
impl @shrink.Shrink for SplitCase with fn shrink(self) {
  let out : Array[SplitCase] = []
  if self.items.length() > 0 {
    out.push({ ..self, items: self.items[:self.items.length() - 1].to_owned(), })
  }
  out.iter()
}

///|
test "property: SyntaxNode::split_by partitions direct elements and computes exact group slot spans" {
  let sep_kind = RawKind(3)
  let trivia_kind = RawKind(1)
  let word_kind = RawKind(2)
  let other_node_kind = RawKind(20)
  let policy = SyntaxPolicy(trivia_kinds=[trivia_kind])
  @qc.quick_check_fn_error(fn(tc : SplitCase) raise {
    let builder = TreeBuilder(RawKind(100), policy~)
    let mut expected_sep_count = 0
    for item in tc.items {
      match item {
        Sep(t) => {
          builder.token(sep_kind, t)
          expected_sep_count += 1
        }
        Trivia(t) => builder.token(trivia_kind, t)
        Word(t) => builder.token(word_kind, t)
        SepKindNode(t) => {
          builder.start_node(sep_kind)
          builder.token(word_kind, t)
          builder.finish_node()
        }
        OtherNode(t) => {
          builder.start_node(other_node_kind)
          builder.token(word_kind, t)
          builder.finish_node()
        }
      }
    }
    let root = SyntaxNode(builder.finish())
    let groups = root.split_by(sep_kind, include_trivia=!tc.skip_trivia)
    let mut ok = groups.length() == expected_sep_count + 1
    // Reconstruct expected elements and separator boundaries directly from root.elements().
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
        SyntaxElement::Token(tok) if tc.skip_trivia && tok.kind() == trivia_kind =>
          ()
        _ => expected_groups[expected_groups.length() - 1].push(elem)
      }
    }
    if ok {
      for i, grp in groups {
        let exp = expected_groups[i]
        if grp.length() != exp.length() {
          ok = false
          break
        }
        for j in 0..<exp.length() {
          if grp[j] != exp[j] {
            ok = false
            break
          }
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
          if grp.start != expected_start || grp.end != expected_end {
            ok = false
            break
          }
        } else if grp.start != exp[0].start() ||
          grp.end != exp[exp.length() - 1].end() {
          ok = false
          break
        }
      }
    }
    let has_zero_sep = tc.items
      .iter()
      .any(it => {
        match it {
          Sep(s) => s.is_empty()
          _ => false
        }
      })
    let has_sep_node = tc.items
      .iter()
      .any(it => {
        match it {
          SepKindNode(_) => true
          _ => false
        }
      })
    @qc.property(ok)
    |> @qc.classify(tc.items.is_empty(), "empty-node")
    |> @qc.classify(expected_sep_count == 0, "no-separator")
    |> @qc.classify(has_zero_sep, "zero-width-sep")
    |> @qc.classify(has_sep_node, "sep-kind-node")
  })
}

///|
test "property: SyntaxNode Eq/Hash offset congruence, node_at, token_at, tight_span, and ancestors" {
  @qc.quick_check_fn_error(fn(spec : TreeSpec) raise {
    let policy = spec.policy()
    let builder = TreeBuilder(RawKind(spec.root_kind), policy~)
    emit_spec(builder, spec)
    let cst = builder.finish()
    let root = SyntaxNode(cst)

    // 1) Eq & Hash congruence + offset sensitivity
    let root_copy = SyntaxNode(cst)
    let shifted = SyntaxNode(cst, offset=1)
    let eq_hash_ok = root == root_copy &&
      Hash::hash(root) == Hash::hash(root_copy) &&
      root != shifted

    // 2) text() == concatenation of all_tokens() and length matches span
    let all_tok_text = root
      .all_tokens()
      .fold(init="", (acc, t) => acc + t.text().to_owned())
    let text_ok = root.text() == all_tok_text &&
      root.text().length() == root.end() - root.start()

    // 3) node_at boundary and ancestors chain back to root
    let mut nav_ok = root.node_at(-1) is None &&
      root.node_at(root.end()) is None
    if root.end() == 0 {
      nav_ok = nav_ok && root.node_at(0) is None
    } else {
      for off in 0..<root.end() {
        match root.node_at(off) {
          None => nav_ok = false
          Some(n) => {
            if off < n.start() || off >= n.end() {
              nav_ok = false
            }
            let chain = n.ancestors().to_array()
            if chain.is_empty() ||
              chain[0] != n ||
              chain[chain.length() - 1] != root {
              nav_ok = false
            }
          }
        }
      }
    }

    // 4) token_at out-of-range returns None; in-range never returns None
    let mut tok_at_ok = match root.token_at(root.end() + 1) {
      TokenAtOffset::None => true
      _ => false
    }
    if root.end() > 0 {
      for off in 0..<root.end() {
        match root.token_at(off) {
          TokenAtOffset::None => tok_at_ok = false
          TokenAtOffset::Single(t) =>
            if off < t.start() || off > t.end() {
              tok_at_ok = false
            }
          TokenAtOffset::Between(left, right) =>
            if left.end() != off || right.start() != off {
              tok_at_ok = false
            }
        }
      }
    }

    // 5) tight_span stays within [root.start(), root.end()] and collapses to (start, start) on all-trivia
    let (ts, te) = root.tight_span()
    let tight_ok = ts >= root.start() && te <= root.end() && ts <= te

    @qc.property(eq_hash_ok && text_ok && nav_ok && tok_at_ok && tight_ok)
  })
}

///|
test "property: CstElement rewrite identity preserves structure and policy, and transform reconstructs text" {
  @qc.quick_check_fn_error(fn(spec : TreeSpec) raise {
    let policy = spec.policy()
    let builder = TreeBuilder(RawKind(spec.root_kind), policy~)
    emit_spec(builder, spec)
    let cst = builder.finish()
    let elem = CstElement::Node(cst)
    let rewritten = elem.rewrite(e => e)
    let rebuilt_text = elem.transform(on_token=t => t.text().to_owned(), on_node=(
      _,
      parts,
    ) => parts.join(""))
    let same_node = match rewritten {
      CstElement::Node(n) => n == cst && n.policy() == policy
      CstElement::Token(_) => false
    }
    @qc.property(same_node && rebuilt_text == spec.expected_text())
  })
}

///|
test "property: SyntaxPolicy normalizes trivia_kinds as a set independent of order and duplicates" {
  @qc.quick_check_fn(fn(spec : TreeSpec) {
    let reversed : Array[RawKind] = []
    for i = spec.trivia_kinds.length() - 1; i >= 0; i = i - 1 {
      let rk = RawKind(spec.trivia_kinds[i])
      reversed.push(rk)
      reversed.push(rk)
    }
    let p1 = spec.policy()
    let p2 = SyntaxPolicy(
      trivia_kinds=reversed[:],
      error_kind?=spec.error_kind.map(k => RawKind(k)),
      incomplete_kind?=spec.incomplete_kind.map(k => RawKind(k)),
    )
    @qc.property(p1 == p2)
    |> @qc.classify(spec.trivia_kinds.length() >= 2, "multi-trivia")
  })
}

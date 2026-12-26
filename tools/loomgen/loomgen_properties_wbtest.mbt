///|
/// Property-based (QuickCheck) and negative validation tests for `loomgen`.

///|
fn qc_pick(random : @splitmix.RandomState, bound : Int32) -> Int32 {
  if bound <= 1 {
    0
  } else {
    let raw = random.next_int()
    let non_neg = if raw < 0 { -(raw + 1) } else { raw }
    non_neg % bound
  }
}

///|
fn qc_bool(random : @splitmix.RandomState) -> Bool {
  qc_pick(random, 2) == 1
}

///|
#derive(Debug, Eq)
struct RegistryCase {
  initial : Array[String]
  kept_mask : Array[Bool]
  added : Array[String]
}

///|
impl @quickcheck.Arbitrary for RegistryCase with fn arbitrary(_size, random) {
  let n_init = 1 + qc_pick(random, 8)
  let initial : Array[String] = []
  let kept_mask : Array[Bool] = []
  for i in 0..<n_init {
    initial.push("Kind" + i.to_string())
    kept_mask.push(qc_bool(random))
  }
  let n_add = 1 + qc_pick(random, 6)
  let added : Array[String] = []
  for i in 0..<n_add {
    added.push("NewKind" + i.to_string())
  }
  { initial, kept_mask, added, }
}

///|
test "property: RawKindRegistry uniqueness, seed preservation, and tombstone non-reuse" {
  let cases : Array[RegistryCase] = @quickcheck.samples(64)
  for case in cases {
    // Run 1: assign initial kinds and emit syntax_kind.mbt
    let reg1 = RawKindRegistry()
    let pairs1 : Array[(String, Int32)] = []
    let seen_raws1 : @hashset.HashSet[Int32] = @hashset.HashSet([])
    for name in case.initial {
      let raw = reg1.assign(name)
      assert_true(!seen_raws1.contains(raw))
      seen_raws1.insert(raw)
      pairs1.push((name, raw))
    }

    let emitted1 = emit_syntax_kind(
      pairs1,
      [],
      @hashset.HashSet([]),
      @hashset.HashSet([]),
      None,
      None,
      reg1.tombstoned_rawns(),
    )
    let extracted1 = extract_raw_pairs(emitted1)
    assert_eq(extracted1.length(), pairs1.length())

    // Run 2: seed from Run 1, drop masked kinds (creating tombstones), add new kinds
    let reg2 = RawKindRegistry()
    reg2.seed(extracted1)
    let kept_pairs : Array[(String, Int32)] = []
    let kept_map : Map[String, Int32] = Map([])
    for i in 0..<case.initial.length() {
      if case.kept_mask[i] {
        let name = case.initial[i]
        let raw = reg2.assign(name)
        // Preserves exact raw ID from Run 1
        assert_eq(raw, pairs1[i].1)
        kept_pairs.push((name, raw))
        kept_map.set(name, raw)
      }
    }
    let added_pairs : Array[(String, Int32)] = []
    let retired = reg2.tombstoned_rawns()
    let retired_set : @hashset.HashSet[Int32] = @hashset.HashSet([])
    for r in retired {
      retired_set.insert(r)
    }
    for name in case.added {
      let raw = reg2.assign(name)
      // Never reuses a tombstoned raw ID
      assert_true(!retired_set.contains(raw))
      added_pairs.push((name, raw))
    }

    // All active raw IDs in Run 2 are unique
    let all2 = kept_pairs + added_pairs
    let seen_raws2 : @hashset.HashSet[Int32] = @hashset.HashSet([])
    for pair in all2 {
      assert_true(!seen_raws2.contains(pair.1))
      seen_raws2.insert(pair.1)
    }

    // Tombstone persistence round-trip through emit_syntax_kind
    let emitted2 = emit_syntax_kind(
      all2,
      [],
      @hashset.HashSet([]),
      @hashset.HashSet([]),
      None,
      None,
      retired,
    )
    let restored_retired = extract_retired_rawns(emitted2)
    assert_eq(restored_retired, retired)
  }
}

///|
#derive(Debug, Eq)
struct PathCase {
  raw : String
}

///|
impl @quickcheck.Arbitrary for PathCase with fn arbitrary(_size, random) {
  let alphabet = ["", ".", "..", "src", "token", "syntax", "out"]
  let absolute = qc_bool(random)
  let count = 1 + qc_pick(random, 6)
  let parts : Array[String] = []
  for _ in 0..<count {
    parts.push(alphabet[qc_pick(random, alphabet.length())])
  }
  let raw = (if absolute { "/" } else { "" }) + parts.join("/")
  { raw, }
}

///|
test "property: normalize_dir is idempotent and canonical" {
  let cases : Array[PathCase] = @quickcheck.samples(64)
  for case in cases {
    let norm1 = normalize_dir(case.raw)
    let norm2 = normalize_dir(norm1)
    assert_eq(norm1, norm2)
    assert_true(!norm1.contains("//"))
    if norm1.length() > 1 {
      assert_true(!norm1.has_suffix("/"))
    }
  }
}

///|
#derive(Debug, Eq)
struct TagCase {
  raw : String
}

///|
impl @quickcheck.Arbitrary for TagCase with fn arbitrary(_size, random) {
  let first_chars = ["a", "z", "A", "Z", "h", "M"]
  let rest_chars = ["a", "Z", "0", "9", "-", ":", "x", "B"]
  let b = StringBuilder()
  b.write_string(first_chars[qc_pick(random, first_chars.length())])
  let len = qc_pick(random, 8)
  for _ in 0..<len {
    b.write_string(rest_chars[qc_pick(random, rest_chars.length())])
  }
  { raw: b.to_string(), }
}

///|
test "property: canonical_tag_name is idempotent and lowercase" {
  let cases : Array[TagCase] = @quickcheck.samples(64)
  for case in cases {
    let c1 = canonical_tag_name(case.raw).unwrap()
    let c2 = canonical_tag_name(c1).unwrap()
    assert_eq(c1, c2)
    assert_eq(c1, c1.to_lower())
  }
}

///|
#derive(Debug, Eq)
struct SpecCase {
  has_trivia : Bool
  has_sync : Bool
  has_token_set : Bool
  has_root : Bool
  has_error_node : Bool
  has_void_elem : Bool
  has_rawtext_elem : Bool
  has_tag : Bool
  view_cardinalities : Array[Int32]
}

///|
impl @quickcheck.Arbitrary for SpecCase with fn arbitrary(_size, random) {
  let n_views = qc_pick(random, 5)
  let view_cardinalities : Array[Int32] = []
  for _ in 0..<n_views {
    view_cardinalities.push(qc_pick(random, 4))
  }
  {
    has_trivia: qc_bool(random),
    has_sync: qc_bool(random),
    has_token_set: qc_bool(random),
    has_root: qc_bool(random),
    has_error_node: qc_bool(random),
    has_void_elem: qc_bool(random),
    has_rawtext_elem: qc_bool(random),
    has_tag: qc_bool(random),
    view_cardinalities,
  }
}

///|
fn render_spec_case(case : SpecCase) -> String {
  let b = StringBuilder()
  if case.has_token_set {
    b.write_string("#loom.token_set(delims, LParen, RParen)\n")
  }
  b.write_string("#loom.token\n")
  b.write_string("pub(all) enum Token {\n")
  b.write_string("  #loom.keyword(\"let\")\n  LetKw\n")
  if case.has_sync {
    b.write_string(
      "  #loom.punct(\"(\")\n  #loom.recovery(\"sync\")\n  LParen\n",
    )
  } else {
    b.write_string("  #loom.punct(\"(\")\n  LParen\n")
  }
  b.write_string("  #loom.punct(\")\")\n  RParen\n")
  b.write_string("  #loom.literal(\"IntToken\")\n  IntLit(Int)\n")
  if case.has_trivia {
    b.write_string("  #loom.trivia\n  Whitespace\n")
  }
  b.write_string("  #loom.error\n  Error\n")
  b.write_string("  #loom.eof\n  EOF\n")
  b.write_string("}\n\n")

  b.write_string("#loom.term\n")
  b.write_string("pub(all) enum Term {\n")
  if case.has_root {
    b.write_string("  #loom.root\n  SourceFile\n")
  }
  b.write_string("  #loom.node\n  ExprNode\n")
  if case.has_void_elem {
    b.write_string("  #loom.node\n  #loom.void\n  BrElem\n")
  }
  if case.has_rawtext_elem {
    b.write_string("  #loom.node\n  #loom.rawtext\n  ScriptElem\n")
  }
  if case.has_tag {
    b.write_string("  #loom.node\n  #loom.tag(\"Div\")\n  DivElem\n")
  }
  if case.has_error_node {
    b.write_string("  #loom.errornode\n  ErrorNode\n")
  }
  let card_names = ["one", "optional", "zero_or_more", "one_or_more"]
  for i in 0..<case.view_cardinalities.length() {
    let card = card_names[case.view_cardinalities[i]]
    b.write_string(
      "  #loom.view(\"ExprNode\", \"child_" +
      i.to_string() +
      "\", \"" +
      card +
      "\")\n",
    )
    b.write_string("  ChildView" + i.to_string() + "\n")
  }
  b.write_string("}\n")
  b.to_string()
}

///|
fn assert_valid_mbt_source(label : String, src : String) -> Unit raise {
  if src.length() == 0 {
    return
  }
  assert_true(!src.contains("with fn "))
  let (_impls, diags) = @parser.parse_string(src)
  if diags.length() > 0 {
    abort(
      label +
      " produced invalid MoonBit syntax: " +
      diags.map(fn(d) { d.msg }).join("; ") +
      "\n---\n" +
      src,
    )
  }
}

///|
test "property: all 6 emitters generate valid MoonBit 1.0 syntax and consistent raw kinds" {
  let cases : Array[SpecCase] = @quickcheck.samples(48)
  for case in cases {
    let src = render_spec_case(case)
    let annotated = parse_annotations(src).unwrap()
    let te = annotated.token_enum.unwrap()
    let term = annotated.term_enum.unwrap()
    let registry = RawKindRegistry()
    let build = build_kinds(te, registry, Some(term)).unwrap()

    let tok_impls = emit_token_impls(te)
    assert_valid_mbt_source("token_impls.g.mbt", tok_impls)
    assert_true(
      tok_impls.contains("pub impl @loom.TokenKinds for Token with eof()"),
    )
    assert_true(
      tok_impls.contains("pub impl @loom.TokenKinds for Token with error()"),
    )
    assert_true(!tok_impls.contains("ToRawKind"))
    assert_true(!tok_impls.contains("trivia()"))

    let syn_kind = emit_syntax_kind(
      build.kinds,
      build.term_kinds,
      build.trivia_set,
      build.error_set,
      build.root_node_name,
      build.error_node_name,
      [],
    )
    assert_valid_mbt_source("syntax_kind.mbt", syn_kind)
    assert_true(
      syn_kind.contains("abort(\"unknown raw kind: \" + n.to_string())"),
    )
    if case.has_root {
      assert_true(
        syn_kind.contains(
          "pub impl @loom.SyntaxKinds for SyntaxKind with root()",
        ),
      )
      assert_true(
        syn_kind.contains(
          "pub impl @loom.SyntaxKinds for SyntaxKind with error()",
        ),
      )
    } else {
      assert_true(!syn_kind.contains("@loom.SyntaxKinds"))
    }

    let sync_pt = emit_sync_point(te)
    assert_valid_mbt_source("sync_point.g.mbt", sync_pt)

    let tok_mem = emit_token_membership(te)
    assert_valid_mbt_source("token_membership.g.mbt", tok_mem)
    if case.has_token_set {
      assert_true(tok_mem.contains("pub fn is_delims(token : Token) -> Bool"))
    } else {
      assert_eq(tok_mem, "")
    }

    match emit_element_props(term) {
      Some(props) => {
        assert_valid_mbt_source("element_props.g.mbt", props)
        assert_eq(props.contains("pub fn is_void_element"), case.has_void_elem)
        assert_eq(
          props.contains("pub fn is_raw_text_element"),
          case.has_rawtext_elem,
        )
        assert_eq(props.contains("pub fn classify_element"), case.has_tag)
      }
      None =>
        assert_true(
          !case.has_void_elem && !case.has_rawtext_elem && !case.has_tag,
        )
    }

    let views = emit_view_accessors(term, "SyntaxKind")
    assert_valid_mbt_source("views.g.mbt", views)
    if case.view_cardinalities.length() > 0 {
      assert_true(views.contains("pub struct ExprNodeProj(@seam.SyntaxNode)"))
      assert_true(views.contains("Some(ExprNodeProj(n))"))
      assert_true(
        views.contains(
          "pub impl @seam.AstView for ExprNodeProj with syntax_node(self)",
        ),
      )
      assert_true(
        views.contains(
          "pub extend ExprNodeProj with @dowdiness/seam.AstView::{syntax_node}",
        ),
      )
      for i in 0..<case.view_cardinalities.length() {
        if case.view_cardinalities[i] == 2 {
          // ViewZeroOrMore must not emit an unused `message~` parameter
          assert_true(
            views.contains(
              "pub fn ExprNodeProj::child_" +
              i.to_string() +
              "(self : ExprNodeProj) -> Iter[@seam.SyntaxNode]",
            ),
          )
        }
      }
    } else {
      assert_eq(views, "")
    }
  }
}

///|
test "parse_annotations rejects removed legacy annotations" {
  let removed = [
    "#loom.pattern(\"[0-9]+\")", "#loom.line_pattern(\"^#\")", "#loom.custom_lex(\"lex_str\")",
    "#loom.payload(\"$0\")", "#loom.lexmode(\"Block\")", "#loom.line_mode", "#loom.fallback_lex(\"lex_text\")",
    "#loom.rule(\"Expr\")",
  ]
  for ann in removed {
    let src = "#loom.token\npub(all) enum T {\n  " +
      ann +
      "\n  #loom.punct(\"x\")\n  X\n}\n"
    match parse_annotations(src) {
      Err(msg) => assert_true(msg.contains("unknown #loom."))
      Ok(_) => abort("expected legacy annotation to be rejected: " + ann)
    }
  }
}

///|
test "parse_annotations rejects invalid error payloads, duplicate roots, and bad tags" {
  // String error payload (all #loom.error payloads are forbidden)
  let bad_err_str =
    #|#loom.token
    #|pub(all) enum T {
    #|  #loom.error
    #|  Error(String)
    #|  #loom.eof
    #|  EOF
    #|}
  assert_true(parse_annotations(bad_err_str) is Err(_))

  // Non-String error payload
  let bad_err_ty =
    #|#loom.token
    #|pub(all) enum T {
    #|  #loom.error
    #|  Error(Int)
    #|  #loom.eof
    #|  EOF
    #|}
  assert_true(parse_annotations(bad_err_ty) is Err(_))

  // Two-arg error payload
  let bad_err_arity =
    #|#loom.token
    #|pub(all) enum T {
    #|  #loom.error
    #|  Error(String, Int)
    #|  #loom.eof
    #|  EOF
    #|}
  assert_true(parse_annotations(bad_err_arity) is Err(_))

  // Multiple #loom.root variants
  let dup_root =
    #|#loom.term
    #|pub(all) enum Term {
    #|  #loom.root
    #|  A
    #|  #loom.root
    #|  B
    #|}
  assert_true(parse_annotations(dup_root) is Err(_))

  // Invalid tag starting with digit
  let bad_tag =
    #|#loom.term
    #|pub(all) enum Term {
    #|  #loom.node
    #|  #loom.tag("1bad")
    #|  Bad
    #|}
  assert_true(parse_annotations(bad_tag) is Err(_))

  // Duplicate canonical tag (case-insensitive)
  let dup_tag =
    #|#loom.term
    #|pub(all) enum Term {
    #|  #loom.node
    #|  #loom.tag("Div")
    #|  Div1
    #|  #loom.node
    #|  #loom.tag("div")
    #|  Div2
    #|}
  assert_true(parse_annotations(dup_tag) is Err(_))
}

///|
test "token_set_output_conflict detects collisions with generated element props" {
  let src =
    #|#loom.token_set(void_element, LBrace)
    #|#loom.token
    #|pub(all) enum Token {
    #|  #loom.punct("{")
    #|  LBrace
    #|}
    #|#loom.term
    #|pub(all) enum Term {
    #|  #loom.node
    #|  #loom.void
    #|  Br
    #|}
  let parsed = parse_annotations(src).unwrap()
  let te = parsed.token_enum.unwrap()
  let term = parsed.term_enum
  assert_true(
    token_set_output_conflict(te, term, "out", "out", false) is Some(_),
  )
  assert_true(
    token_set_output_conflict(te, term, "tok_out", "syn_out", false) is None,
  )
  assert_true(token_set_output_conflict(te, term, "out", "out", true) is None)
}

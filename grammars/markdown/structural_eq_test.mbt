///|
fn parse_ir_for_structural_eq(source : String) -> @ir.Node {
  markdown_ir_from_source(@diagnostic.SourceId("structural-eq-test"), source)
}

///|
test "structural_eq: unchanged blocks across offset-shifted documents" {
  let blocks_source =
    #|# Heading One
    #|
    #|Paragraph with *em*, **strong**, `code`, <span>html</span>,
    #|soft break and hard break\
    #|next line.
    #|
    #|- [x] Done task with [inline](https://example.com "T") and ![alt](https://example.com/a.png)
    #|- [ ] Open task with <https://example.com> and <user@example.com>
    #|
    #|1. [x] Ordered task with [ref][r]
    #|
    #|> Quoted paragraph
    #|
    #|```moonbit
    #|let x = 1
    #|```
    #|
    #|    indented code
    #|
    #|<div>block html</div>
    #|
    #|---
    #|
    #|[r]: https://example.org "Ref"
    #|
  let shifted_source = "Prepended paragraph shifting all offsets.\n\n" +
    blocks_source

  let doc_a = parse_ir_for_structural_eq(blocks_source)
  let doc_b = parse_ir_for_structural_eq(shifted_source)
  let blocks_a = doc_a.children()
  let blocks_b = doc_b.children()

  inspect(blocks_b.length() == blocks_a.length() + 1, content="true")
  for i in 0..<blocks_a.length() {
    let block_a = blocks_a[i]
    let block_b = blocks_b[i + 1]
    // Derived Eq compares origins, so offset-shifted blocks are not `==`.
    inspect(block_a == block_b, content="false")
    inspect(block_a.structural_eq(block_b), content="true")
    inspect(block_b.structural_eq(block_a), content="true")
  }
}

///|
test "structural_eq: detects semantic and syntactic distinctions" {
  // CodeBlockKind::Fenced(closed=true) vs closed=false
  let fenced_closed = parse_ir_for_structural_eq("```txt\nhello\n```\n")
  let fenced_unclosed = parse_ir_for_structural_eq("```txt\nhello\n")
  inspect(fenced_closed.structural_eq(fenced_unclosed), content="false")

  // CodeBlockKind::Fenced vs Indented
  let fenced_no_info = parse_ir_for_structural_eq("```\nhello\n```\n")
  let indented_code = parse_ir_for_structural_eq("    hello\n")
  inspect(fenced_no_info.structural_eq(indented_code), content="false")

  // CodeBlockKind::Fenced info difference
  let fenced_rust = parse_ir_for_structural_eq("```rust\nhello\n```\n")
  inspect(fenced_closed.structural_eq(fenced_rust), content="false")

  // Task.checked difference & task vs non-task
  let task_checked = parse_ir_for_structural_eq("- [x] item\n")
  let task_unchecked = parse_ir_for_structural_eq("- [ ] item\n")
  let list_plain = parse_ir_for_structural_eq("- item\n")
  inspect(task_checked.structural_eq(task_unchecked), content="false")
  inspect(task_unchecked.structural_eq(list_plain), content="false")

  // LinkSurface.form differences (same destination and label, different form)
  let link_inline = parse_ir_for_structural_eq("[a](https://example.com)\n")
  let link_full = parse_ir_for_structural_eq(
    "[a][r]\n\n[r]: https://example.com\n",
  )
  let link_collapsed = parse_ir_for_structural_eq(
    "[a][]\n\n[a]: https://example.com\n",
  )
  let link_shortcut = parse_ir_for_structural_eq(
    "[a]\n\n[a]: https://example.com\n",
  )
  inspect(link_inline.structural_eq(link_full), content="false")
  inspect(link_full.structural_eq(link_collapsed), content="false")
  inspect(link_collapsed.structural_eq(link_shortcut), content="false")

  // Heading depth
  let h1 = parse_ir_for_structural_eq("# Title\n")
  let h2 = parse_ir_for_structural_eq("## Title\n")
  inspect(h1.structural_eq(h2), content="false")

  // List spread (tight vs loose)
  let tight_list = parse_ir_for_structural_eq("- a\n- b\n")
  let loose_list = parse_ir_for_structural_eq("- a\n\n- b\n")
  inspect(tight_list.structural_eq(loose_list), content="false")

  // List marker differences
  let dash_list = parse_ir_for_structural_eq("- a\n")
  let star_list = parse_ir_for_structural_eq("* a\n")
  inspect(dash_list.structural_eq(star_list), content="false")

  let ord_dot = parse_ir_for_structural_eq("1. a\n")
  let ord_paren = parse_ir_for_structural_eq("1) a\n")
  let ord_start2 = parse_ir_for_structural_eq("2. a\n")
  inspect(ord_dot.structural_eq(ord_paren), content="false")
  inspect(ord_dot.structural_eq(ord_start2), content="false")

  // HardBreakSurface differences
  let hb_spaces2 = parse_ir_for_structural_eq("a  \nb\n")
  let hb_spaces3 = parse_ir_for_structural_eq("a   \nb\n")
  let hb_backslash = parse_ir_for_structural_eq("a\\\nb\n")
  inspect(hb_spaces2.structural_eq(hb_spaces3), content="false")
  inspect(hb_spaces2.structural_eq(hb_backslash), content="false")

  // Child structure differences
  let em_node = parse_ir_for_structural_eq("*hello*\n")
  let strong_node = parse_ir_for_structural_eq("**hello**\n")
  let extra_child = parse_ir_for_structural_eq("*hello* world\n")
  inspect(em_node.structural_eq(strong_node), content="false")
  inspect(em_node.structural_eq(extra_child), content="false")
}

///|
fn structural_eq_generated_block(seed : Int32) -> String {
  let n = markdown_property_small_nonnegative(seed)
  let word = "w" + n.to_string()
  match n % 10 {
    0 => "#".repeat(n % 6 + 1) + " " + word + "\n"
    1 =>
      "Para " +
      word +
      " *em* **strong** `" +
      word +
      "` [l](https://example.com/" +
      word +
      ")\n"
    2 => "- [x] " + word + "\n- [ ] next_" + word + "\n"
    3 => "1. [ ] " + word + "\n2. item_" + word + "\n"
    4 => "```txt\n" + word + "\n```\n"
    5 => "    " + word + "\n"
    6 => "> " + word + " <https://example.com/" + word + ">\n"
    7 => "![img](https://example.com/" + word + ".png)\n"
    8 => "---\n"
    _ => word + "  \nnext_" + word + "\n"
  }
}

///|
fn structural_eq_generated_document(seed : Int32) -> String {
  let n = markdown_property_small_nonnegative(seed)
  let block_count = n % 5 + 1
  let buf = StringBuilder()
  for i in 0..<block_count {
    if i > 0 {
      buf.write_string("\n")
    }
    buf.write_string(structural_eq_generated_block(seed + i * 37))
  }
  buf.to_string()
}

///|
fn assert_reflexive_recursive(node : @ir.Node) -> Unit raise {
  inspect(node.structural_eq(node), content="true")
  for child in node.children() {
    assert_reflexive_recursive(child)
  }
}

///|
test "property: Node::structural_eq is reflexive" {
  let seeds : Array[Int32] = @quickcheck.samples(64)
  for seed in seeds {
    let doc = parse_ir_for_structural_eq(structural_eq_generated_document(seed))
    assert_reflexive_recursive(doc)
  }
}

///|
test "property: Node::structural_eq is symmetric" {
  let seeds : Array[Int32] = @quickcheck.samples(64)
  for i in 0..<seeds.length() {
    let s1 = seeds[i]
    let s2 = seeds[(i + 1) % seeds.length()]
    let doc1 = parse_ir_for_structural_eq(structural_eq_generated_document(s1))
    let doc2 = parse_ir_for_structural_eq(structural_eq_generated_document(s2))
    let doc1_shifted = parse_ir_for_structural_eq(
      "\n\n" + structural_eq_generated_document(s1),
    )
    inspect(
      doc1.structural_eq(doc2) == doc2.structural_eq(doc1),
      content="true",
    )
    inspect(
      doc1.structural_eq(doc1_shifted) == doc1_shifted.structural_eq(doc1),
      content="true",
    )
    inspect(doc1.structural_eq(doc1_shifted), content="true")
  }
}

///|
test "property: Node::structural_eq is invariant under offset shifts" {
  let seeds : Array[Int32] = @quickcheck.samples(64)
  for seed in seeds {
    let n = markdown_property_small_nonnegative(seed)
    let body = structural_eq_generated_document(seed)
    let base_doc = parse_ir_for_structural_eq(body)
    let base_blocks = base_doc.children()

    // Shift by blank lines: whole document and all blocks stay structurally equal.
    let blank_lines = "\n".repeat(n % 4 + 1)
    let blank_shifted_doc = parse_ir_for_structural_eq(blank_lines + body)
    inspect(base_doc == blank_shifted_doc, content="false")
    inspect(base_doc.structural_eq(blank_shifted_doc), content="true")

    // Shift by prepending a paragraph: every subsequent block stays structurally equal.
    let prefix = "Prefix_" + n.to_string() + "\n\n"
    let para_shifted_doc = parse_ir_for_structural_eq(prefix + body)
    let shifted_blocks = para_shifted_doc.children()
    inspect(shifted_blocks.length() == base_blocks.length() + 1, content="true")
    for i in 0..<base_blocks.length() {
      let orig = base_blocks[i]
      let shifted = shifted_blocks[i + 1]
      inspect(orig == shifted, content="false")
      inspect(orig.structural_eq(shifted), content="true")
      inspect(shifted.structural_eq(orig), content="true")
    }
  }
}

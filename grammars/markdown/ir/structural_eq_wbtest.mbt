///|
test "structural_eq: ignores origins and diagnostics on Raw and Recovered" {
  let sid = @diagnostic.SourceId("structural-eq-wbtest")
  let diag1 = wbtest_lexer_diagnostic_at(sid, 0, 3, "first diagnostic")
  let diag2 = wbtest_lexer_diagnostic_at(sid, 10, 15, "different diagnostic")

  let raw_a = Node::raw(sid, "raw text", Origin(start=0, end=8), [diag1])
  let raw_b = Node::raw(sid, "raw text", Origin(start=20, end=28), [diag2])
  let raw_diff = Node::raw(sid, "other raw", Origin(start=0, end=9), [diag1])
  inspect(raw_a == raw_b, content="false")
  inspect(raw_a.structural_eq(raw_b), content="true")
  inspect(raw_a.structural_eq(raw_diff), content="false")

  let rec_a = Node::recovered(sid, "bad", Origin(start=1, end=4), [diag1])
  let rec_b = Node::recovered(sid, "bad", Origin(start=31, end=34), [diag2])
  let rec_diff = Node::recovered(sid, "worse", Origin(start=1, end=6), [diag1])
  inspect(rec_a == rec_b, content="false")
  inspect(rec_a.structural_eq(rec_b), content="true")
  inspect(rec_a.structural_eq(rec_diff), content="false")
  inspect(raw_a.structural_eq(rec_a), content="false")
}

///|
test "structural_eq: Unsupported compares message and ignores origin" {
  let a = Node::unsupported("unsupported feature", Origin(start=0, end=5))
  let b = Node::unsupported("unsupported feature", Origin(start=40, end=45))
  let c = Node::unsupported("other feature", Origin(start=0, end=5))
  inspect(a == b, content="false")
  inspect(a.structural_eq(b), content="true")
  inspect(a.structural_eq(c), content="false")
}

///|
test "structural_eq: Task ignores marker_origin and compares checked state" {
  let item_checked_a = Node::list_item(
    [Node::text("todo", Origin(start=6, end=10))],
    Origin(start=0, end=10),
    spread=false,
    Some(Origin(start=6, end=10)),
    marker=Some(@token.UnorderedListMarker::Dash),
    task=Task(checked=true, marker_origin=Origin(start=2, end=5)),
  )
  let item_checked_b = Node::list_item(
    [Node::text("todo", Origin(start=106, end=110))],
    Origin(start=100, end=110),
    spread=false,
    Some(Origin(start=106, end=110)),
    marker=Some(@token.UnorderedListMarker::Dash),
    task=Task(checked=true, marker_origin=Origin(start=102, end=105)),
  )
  let item_unchecked = Node::list_item(
    [Node::text("todo", Origin(start=6, end=10))],
    Origin(start=0, end=10),
    spread=false,
    Some(Origin(start=6, end=10)),
    marker=Some(@token.UnorderedListMarker::Dash),
    task=Task(checked=false, marker_origin=Origin(start=2, end=5)),
  )
  let item_no_task = Node::list_item(
    [Node::text("todo", Origin(start=6, end=10))],
    Origin(start=0, end=10),
    spread=false,
    Some(Origin(start=6, end=10)),
    marker=Some(@token.UnorderedListMarker::Dash),
  )

  inspect(item_checked_a == item_checked_b, content="false")
  inspect(item_checked_a.structural_eq(item_checked_b), content="true")
  inspect(item_checked_a.structural_eq(item_unchecked), content="false")
  inspect(item_checked_a.structural_eq(item_no_task), content="false")
  inspect(item_no_task.structural_eq(item_checked_a), content="false")
}

///|
test "structural_eq: LinkSurface ignores origins and distinguishes form" {
  let link_inline_a = Node::link_with_metadata(
    [Node::text("label", Origin(start=1, end=6))],
    "https://example.com",
    Some("Title"),
    LinkReferenceForm::Inline,
    Origin(start=0, end=35),
    Some(Origin(start=1, end=6)),
    None,
    Some(Origin(start=8, end=27)),
    Some(Origin(start=28, end=34)),
  )
  let link_inline_b = Node::link_with_metadata(
    [Node::text("label", Origin(start=51, end=56))],
    "https://example.com",
    Some("Title"),
    LinkReferenceForm::Inline,
    Origin(start=50, end=85),
    Some(Origin(start=51, end=56)),
    None,
    Some(Origin(start=58, end=77)),
    Some(Origin(start=78, end=84)),
  )
  let link_full_ref = Node::link_with_metadata(
    [Node::text("label", Origin(start=1, end=6))],
    "https://example.com",
    Some("Title"),
    LinkReferenceForm::FullReference,
    Origin(start=0, end=12),
    Some(Origin(start=1, end=6)),
    Some(Origin(start=8, end=11)),
    None,
    None,
  )
  let image_inline_a = Node::image_from_link(
    link_inline_a,
    Origin(start=0, end=36),
  )
  let image_inline_b = Node::image_from_link(
    link_inline_b,
    Origin(start=50, end=86),
  )
  let image_full_ref = Node::image_from_link(
    link_full_ref,
    Origin(start=0, end=13),
  )

  inspect(link_inline_a == link_inline_b, content="false")
  inspect(link_inline_a.structural_eq(link_inline_b), content="true")
  inspect(link_inline_a.structural_eq(link_full_ref), content="false")
  inspect(link_inline_a.structural_eq(image_inline_a), content="false")
  inspect(image_inline_a.structural_eq(image_inline_b), content="true")
  inspect(image_inline_a.structural_eq(image_full_ref), content="false")
}

///|
test "structural_eq: CodeBlock, Autolink, HardBreak, and inline/block leaves" {
  let cb_closed_a = Node::code_block(
    "fn main() {}\n",
    CodeBlockKind::Fenced(info=Some("moonbit"), closed=true),
    Origin(start=0, end=28),
    Some(Origin(start=11, end=24)),
  )
  let cb_closed_b = Node::code_block(
    "fn main() {}\n",
    CodeBlockKind::Fenced(info=Some("moonbit"), closed=true),
    Origin(start=50, end=78),
    Some(Origin(start=61, end=74)),
  )
  let cb_unclosed = Node::code_block(
    "fn main() {}\n",
    CodeBlockKind::Fenced(info=Some("moonbit"), closed=false),
    Origin(start=0, end=24),
    Some(Origin(start=11, end=24)),
  )
  let cb_indented = Node::code_block(
    "fn main() {}\n",
    CodeBlockKind::Indented,
    Origin(start=0, end=17),
    Some(Origin(start=4, end=17)),
  )
  inspect(cb_closed_a.structural_eq(cb_closed_b), content="true")
  inspect(cb_closed_a.structural_eq(cb_unclosed), content="false")
  inspect(cb_closed_a.structural_eq(cb_indented), content="false")

  let auto_uri_a = Node::autolink(
    AutolinkKind::Uri,
    "https://example.com",
    "https://example.com",
    Origin(start=0, end=21),
    Some(Origin(start=1, end=20)),
    Some(Origin(start=1, end=20)),
  )
  let auto_uri_b = Node::autolink(
    AutolinkKind::Uri,
    "https://example.com",
    "https://example.com",
    Origin(start=30, end=51),
    Some(Origin(start=31, end=50)),
    Some(Origin(start=31, end=50)),
  )
  let auto_email = Node::autolink(
    AutolinkKind::Email,
    "https://example.com",
    "https://example.com",
    Origin(start=0, end=21),
    Some(Origin(start=1, end=20)),
    Some(Origin(start=1, end=20)),
  )
  inspect(auto_uri_a.structural_eq(auto_uri_b), content="true")
  inspect(auto_uri_a.structural_eq(auto_email), content="false")

  let hb_sp2_a = Node::hard_break(
    HardBreakSurface::TrailingSpaces(2),
    Origin(start=5, end=8),
  )
  let hb_sp2_b = Node::hard_break(
    HardBreakSurface::TrailingSpaces(2),
    Origin(start=25, end=28),
  )
  let hb_sp3 = Node::hard_break(
    HardBreakSurface::TrailingSpaces(3),
    Origin(start=5, end=9),
  )
  let hb_bs = Node::hard_break(
    HardBreakSurface::Backslash,
    Origin(start=5, end=7),
  )
  inspect(hb_sp2_a.structural_eq(hb_sp2_b), content="true")
  inspect(hb_sp2_a.structural_eq(hb_sp3), content="false")
  inspect(hb_sp2_a.structural_eq(hb_bs), content="false")

  let tb_a = Node::thematic_break(Origin(start=0, end=3))
  let tb_b = Node::thematic_break(Origin(start=10, end=13))
  let sb_a = Node::soft_break(Origin(start=4, end=5))
  let sb_b = Node::soft_break(Origin(start=14, end=15))
  inspect(tb_a.structural_eq(tb_b), content="true")
  inspect(sb_a.structural_eq(sb_b), content="true")
  inspect(tb_a.structural_eq(sb_a), content="false")
}

///|
fn link_surface_structural_eq(a : LinkSurface, b : LinkSurface) -> Bool {
  let {
    form: form_a,
    label_origin: _,
    reference_label_origin: _,
    destination_origin: _,
    title_origin: _,
  } = a
  let {
    form: form_b,
    label_origin: _,
    reference_label_origin: _,
    destination_origin: _,
    title_origin: _,
  } = b
  form_a == form_b
}

///|
fn task_structural_eq(a : Task, b : Task) -> Bool {
  let { checked: checked_a, marker_origin: _, } = a
  let { checked: checked_b, marker_origin: _, } = b
  checked_a == checked_b
}

///|
fn option_task_structural_eq(a : Task?, b : Task?) -> Bool {
  match (a, b) {
    (None, None) => true
    (Some(ta), Some(tb)) => task_structural_eq(ta, tb)
    (None, Some(_)) | (Some(_), None) => false
  }
}

///|
fn children_structural_eq(
  a : ReadOnlyArray[Node],
  b : ReadOnlyArray[Node],
) -> Bool {
  if physical_equal(a, b) {
    return true
  }
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    if !a[i].structural_eq(b[i]) {
      break false
    }
  } nobreak {
    true
  }
}

///|
/// Return whether two MarkdownIR nodes have identical structure and semantic
/// content, ignoring all source `Origin` ranges and node-attached diagnostics.
///
/// Unlike derived `Eq` (`==`), which compares source offsets and diagnostics
/// for snapshot identity, `structural_eq` treats unchanged subtrees across
/// offset-shifted documents as equal while preserving semantic and syntactic
/// distinctions such as heading depth, list spread/marker, task checked state,
/// `CodeBlockKind` (including `closed`), `LinkSurface.form`, `HardBreakSurface`,
/// and `AutolinkKind`.
pub fn Node::structural_eq(self : Node, other : Node) -> Bool {
  if physical_equal(self, other) {
    return true
  }
  let { node: node_a, origin: _, } = self
  let { node: node_b, origin: _, } = other
  match node_a {
    Document(c1) => node_b is Document(c2) && children_structural_eq(c1, c2)
    Heading(d1, c1, _) =>
      node_b is Heading(d2, c2, _) && d1 == d2 && children_structural_eq(c1, c2)
    Paragraph(c1, _) =>
      node_b is Paragraph(c2, _) && children_structural_eq(c1, c2)
    BlockQuote(c1) => node_b is BlockQuote(c2) && children_structural_eq(c1, c2)
    UnorderedList(c1, s1, m1) =>
      node_b is UnorderedList(c2, s2, m2) &&
      s1 == s2 &&
      m1 == m2 &&
      children_structural_eq(c1, c2)
    OrderedList(c1, s1, m1) =>
      node_b is OrderedList(c2, s2, m2) &&
      s1 == s2 &&
      m1 == m2 &&
      children_structural_eq(c1, c2)
    ListItem(c1, s1, _, m1, t1) =>
      node_b is ListItem(c2, s2, _, m2, t2) &&
      s1 == s2 &&
      m1 == m2 &&
      option_task_structural_eq(t1, t2) &&
      children_structural_eq(c1, c2)
    OrderedListItem(c1, s1, _, m1, t1) =>
      node_b is OrderedListItem(c2, s2, _, m2, t2) &&
      s1 == s2 &&
      m1 == m2 &&
      option_task_structural_eq(t1, t2) &&
      children_structural_eq(c1, c2)
    CodeBlock(v1, k1, _) =>
      node_b is CodeBlock(v2, k2, _) && v1 == v2 && k1 == k2
    HtmlBlock(v1, _) => node_b is HtmlBlock(v2, _) && v1 == v2
    ThematicBreak => node_b is ThematicBreak
    Text(v1) => node_b is Text(v2) && v1 == v2
    Bold(c1, _) => node_b is Bold(c2, _) && children_structural_eq(c1, c2)
    Italic(c1, _) => node_b is Italic(c2, _) && children_structural_eq(c1, c2)
    InlineCode(v1, _) => node_b is InlineCode(v2, _) && v1 == v2
    Link(c1, d1, t1, s1) =>
      node_b is Link(c2, d2, t2, s2) &&
      d1 == d2 &&
      t1 == t2 &&
      link_surface_structural_eq(s1, s2) &&
      children_structural_eq(c1, c2)
    Image(c1, d1, t1, s1) =>
      node_b is Image(c2, d2, t2, s2) &&
      d1 == d2 &&
      t1 == t2 &&
      link_surface_structural_eq(s1, s2) &&
      children_structural_eq(c1, c2)
    Autolink(k1, disp1, dest1, _, _) =>
      node_b is Autolink(k2, disp2, dest2, _, _) &&
      k1 == k2 &&
      disp1 == disp2 &&
      dest1 == dest2
    InlineHtml(v1, _) => node_b is InlineHtml(v2, _) && v1 == v2
    SoftBreak => node_b is SoftBreak
    HardBreak(s1) => node_b is HardBreak(s2) && s1 == s2
    Unsupported(m1) => node_b is Unsupported(m2) && m1 == m2
    Raw(v1, _) => node_b is Raw(v2, _) && v1 == v2
    Recovered(v1, _) => node_b is Recovered(v2, _) && v1 == v2
  }
}

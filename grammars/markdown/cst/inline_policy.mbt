///|
/// Which tokens end inline content. List items carry whether an ordered marker
/// may interrupt them.
priv enum InlineParsePolicy {
  Paragraph
  LineBound
  ListItem(Bool)
  SetextHeading
  ListItemSetextHeading(Bool)
}

///|
fn InlineParsePolicy::allows_ordered_marker(self : InlineParsePolicy) -> Bool {
  match self {
    Paragraph | LineBound | SetextHeading => true
    ListItem(allow_ordered_marker)
    | ListItemSetextHeading(allow_ordered_marker) => allow_ordered_marker
  }
}

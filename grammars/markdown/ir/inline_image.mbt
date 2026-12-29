///|
fn inline_image_bang_start(
  previous : Node,
  link : Node,
  source : String,
) -> Int32? {
  guard previous.origin().end == link.origin().start else { return None }
  guard previous.node is Text(value) && value.has_suffix("!") else {
    return None
  }
  let bang_start = previous.origin().end - 1
  guard source.get_char(bang_start) is Some('!') &&
    !@line_metrics.preceded_by_odd_backslashes(source, bang_start) else {
    return None
  }
  Some(bang_start)
}

///|
fn resolve_inline_images(
  children : Array[Node],
  source : String,
) -> Array[Node] {
  let resolved : Array[Node] = []
  for child in children {
    match (resolved.last(), child.node) {
      (Some(previous), Link(_, _, _, _)) =>
        match inline_image_bang_start(previous, child, source) {
          Some(bang_start) => {
            let previous = resolved.pop().unwrap()
            guard previous.node is Text(value) else {
              abort("inline image bang owner must be text")
            }
            let remaining = value[:value.length() - 1].to_owned()
            if !remaining.is_empty() {
              resolved.push(
                Node::text(
                  remaining,
                  Origin(start=previous.origin().start, end=bang_start),
                ),
              )
            }
            resolved.push(
              Node::image_from_link(
                child,
                Origin(start=bang_start, end=child.origin().end),
              ),
            )
          }
          None => resolved.push(child)
        }
      _ => resolved.push(child)
    }
  }
  resolved
}

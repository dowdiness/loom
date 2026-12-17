///|
fn raw_html_policy_origin(value : String) -> Origin {
  Origin(start=0, end=value.length())
}

///|
fn render_raw_html_for_test(
  value : String,
  origin : Origin,
  surface : RawHtmlSurface,
  policy : RawHtmlPolicy,
) -> String raise HtmlRenderError {
  let buf = StringBuilder()
  write_valid_raw_html(buf, value, origin, surface, policy)
  buf.to_string()
}

///|
test "raw HTML policy core: block and inline surfaces cover all policies" {
  let value = "<span title=\"x\">&</span>"
  let origin = raw_html_policy_origin(value)
  for surface in [RawHtmlBlock, RawHtmlInline] {
    assert_eq(
      render_raw_html_for_test(value, origin, surface, Escape),
      "&lt;span title=&quot;x&quot;&gt;&amp;&lt;/span&gt;",
    )
    assert_eq(render_raw_html_for_test(value, origin, surface, Omit), "")
    assert_eq(
      render_raw_html_for_test(value, origin, surface, Passthrough),
      value,
    )
    let rejected : Result[String, HtmlRenderError] = Ok(
      render_raw_html_for_test(value, origin, surface, Reject),
    ) catch {
      err => Err(err)
    }
    assert_eq(rejected, Err(RawHtmlRejected(surface, origin)))
  }
}

///|
test "raw HTML policy adapter: product default escapes and conformance is explicit" {
  let value = "<div>\nraw & html\n</div>\n"
  let origin = raw_html_policy_origin(value)
  let ir = Node::html_block(value, origin, Some(origin))
  inspect(
    to_html(ir),
    content="&lt;div&gt;\nraw &amp; html\n&lt;/div&gt;\n",
  )
  assert_eq(
    to_html_checked(ir, Escape),
    "&lt;div&gt;\nraw &amp; html\n&lt;/div&gt;\n",
  )
  assert_eq(to_html_checked(ir, Omit), "")
  assert_eq(to_html_checked(ir, Passthrough), value)
  let rejected : Result[String, HtmlRenderError] = Ok(
    to_html_checked(ir, Reject),
  ) catch {
    err => Err(err)
  }
  assert_eq(rejected, Err(RawHtmlRejected(RawHtmlBlock, origin)))
}

///|
test "raw HTML policy adapter: nested rejection preserves the HTML origin" {
  let value = "<div>nested</div>\n"
  let child_origin = Origin(start=7, end=7 + value.length())
  let container_origin = Origin(start=0, end=child_origin.end)
  let html = Node::html_block(value, child_origin, Some(child_origin))
  let quote = Node::{ node: BlockQuote([html]), origin: container_origin }
  let ir = Node::document([quote], container_origin)
  let rejected : Result[String, HtmlRenderError] = Ok(
    to_html_checked(ir, Reject),
  ) catch {
    err => Err(err)
  }
  assert_eq(rejected, Err(RawHtmlRejected(RawHtmlBlock, child_origin)))
  assert_eq(to_html_checked(ir, Omit), "<blockquote>\n</blockquote>\n")
}

///|
test "raw HTML policy adapter: malformed recovery Raw stays escaped" {
  let value = "<broken>"
  let origin = raw_html_policy_origin(value)
  let ir = Node::{ node: Raw(value, []), origin }
  for policy in [Escape, Omit, Reject, Passthrough] {
    assert_eq(to_html_checked(ir, policy), "&lt;broken&gt;")
  }
}

///|
test "raw HTML policy adapter: mdast preserves valid HTML independently" {
  let value = "<div>ok</div>\n"
  let origin = raw_html_policy_origin(value)
  let ir = Node::html_block(value, origin, Some(origin))
  for policy in [Escape, Omit, Reject, Passthrough] {
    ignore(to_html_checked(ir, policy)) catch {
      _ => ()
    }
    inspect(
      to_mdast_json(ir).stringify(),
      content="{\"type\":\"html\",\"value\":\"<div>ok</div>\\n\"}",
    )
  }
}

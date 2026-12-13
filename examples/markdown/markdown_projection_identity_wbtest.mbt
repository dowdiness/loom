///|
fn parsed_markdown_identity_leaves(
  source_id : @diagnostic.SourceId,
  source : String,
) -> Array[MarkdownIdentityLeaf] raise {
  let (cst, _) = parse_cst(source_id, source)
  let ir = experimental_markdown_ir_from_syntax(
    source_id,
    @seam.SyntaxNode::from_cst(cst),
  )
  markdown_ir_identity_leaves(ir)
}

///|
test "MarkdownIR identity leaves: emit semantic anchors in preorder" {
  let heading_origin = MarkdownIROrigin(start=0, end=7)
  let heading_content_origin = MarkdownIROrigin(start=2, end=7)
  let link_origin = MarkdownIROrigin(start=2, end=7)
  let label_origin = MarkdownIROrigin(start=3, end=4)
  let destination_origin = MarkdownIROrigin(start=6, end=7)
  let text_origin = MarkdownIROrigin(start=3, end=4)
  let ir = MarkdownIR::document(
    [
      MarkdownIR::heading(
        1,
        [
          MarkdownIR::link(
            [MarkdownIR::text("x", text_origin)],
            "u",
            link_origin,
            Some(label_origin),
            Some(destination_origin),
          ),
        ],
        heading_origin,
        Some(heading_content_origin),
      ),
    ],
    heading_origin,
  )
  inspect(
    @debug.to_string(markdown_ir_identity_leaves(ir)),
    content=@debug.to_string([
      MarkdownIdentityLeaf::new(
        heading_content_origin,
        MarkdownSemanticKey::Heading(1),
      ),
      MarkdownIdentityLeaf::new(label_origin, MarkdownSemanticKey::LinkLabel),
      MarkdownIdentityLeaf::new(
        destination_origin,
        MarkdownSemanticKey::LinkDestination("u"),
      ),
      MarkdownIdentityLeaf::new(text_origin, MarkdownSemanticKey::Text),
    ]),
  )
}

///|
test "MarkdownIR identity leaves: omit unsafe and non-semantic nodes" {
  let source_id = @diagnostic.SourceId("markdown-identity-unsafe-nodes")
  let origin = MarkdownIROrigin(start=0, end=1)
  let ir = MarkdownIR::document(
    [
      MarkdownIR::raw(source_id, "?", origin, []),
      MarkdownIR::recovered(source_id, RECOVERED_PARSE_ERROR, origin, []),
      MarkdownIR::unsupported("unsupported", origin),
      MarkdownIR::block_quote([], origin),
    ],
    origin,
  )
  inspect(@debug.to_string(markdown_ir_identity_leaves(ir)), content="[]")
}

///|
test "MarkdownIR identity keys: encode component lengths injectively" {
  let origin = MarkdownIROrigin(start=2, end=8)
  let key = MarkdownSemanticKey::LinkDestination("1:2|3:")
  inspect(key.projection_key(), content="15:LinkDestination6:1:2|3:")
  let leaf = MarkdownIdentityLeaf::new(origin, key).projection_leaf()
  let expected_leaf = @projection.LeafSpan(
    range=@diagnostic.TextRange::from_offsets(2, 8) catch {
      _ => abort("invalid range")
    },
    key="15:LinkDestination6:1:2|3:",
  )
  inspect(leaf == expected_leaf, content="true")
  let heading_twelve = MarkdownSemanticKey::Heading(12).projection_key()
  let heading_one = MarkdownSemanticKey::Heading(1).projection_key()
  inspect(heading_twelve != heading_one, content="true")
}

///|
test "MarkdownIR identity keys: link label fingerprint erases formatting only" {
  let text_origin = MarkdownIROrigin(start=0, end=5)
  let wrapper_origin = MarkdownIROrigin(start=0, end=7)
  let plain = [MarkdownIR::text("plain", text_origin)]
  let formatted = [
    MarkdownIR::bold(
      [MarkdownIR::text("plain", text_origin)],
      wrapper_origin,
      Some(text_origin),
    ),
  ]
  let changed = [MarkdownIR::text("changed", text_origin)]
  let plain_fingerprint = normalized_link_label_fingerprint(
    ReadOnlyArray::from_array(plain),
  )
  let formatted_fingerprint = normalized_link_label_fingerprint(
    ReadOnlyArray::from_array(formatted),
  )
  let changed_fingerprint = normalized_link_label_fingerprint(
    ReadOnlyArray::from_array(changed),
  )
  inspect(plain_fingerprint == formatted_fingerprint, content="true")
  inspect(plain_fingerprint != changed_fingerprint, content="true")
}

///|
test "MarkdownIR identity keys: link label fingerprint retains child boundaries" {
  let origin = MarkdownIROrigin(start=0, end=1)
  let link_with_one_child_then_text = [
    MarkdownIR::link(
      [MarkdownIR::text("a", origin)],
      "u",
      origin,
      Some(origin),
      Some(origin),
    ),
    MarkdownIR::text("b", origin),
  ]
  let link_with_two_children = [
    MarkdownIR::link(
      [MarkdownIR::text("a", origin), MarkdownIR::text("b", origin)],
      "u",
      origin,
      Some(origin),
      Some(origin),
    ),
  ]
  let split_fingerprint = normalized_link_label_fingerprint(
    ReadOnlyArray::from_array(link_with_one_child_then_text),
  )
  let nested_fingerprint = normalized_link_label_fingerprint(
    ReadOnlyArray::from_array(link_with_two_children),
  )
  inspect(split_fingerprint != nested_fingerprint, content="true")
}

///|
test "MarkdownIR identity leaves: preserve parsed semantic anchor order" {
  let source_id = @diagnostic.SourceId("markdown-identity-parsed-anchor-order")
  let source = "# [*plain*](u)\n"
  let (cst, _) = parse_cst(source_id, source)
  let ir = experimental_markdown_ir_from_syntax(
    source_id,
    @seam.SyntaxNode::from_cst(cst),
  )
  inspect(
    @debug.to_string(markdown_ir_identity_leaves(ir)),
    content=@debug.to_string([
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=2, end=14),
        MarkdownSemanticKey::Heading(1),
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=3, end=10),
        MarkdownSemanticKey::LinkLabel,
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=12, end=13),
        MarkdownSemanticKey::LinkDestination("u"),
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=4, end=9),
        MarkdownSemanticKey::Text,
      ),
    ]),
  )
}

///|
test "MarkdownIR identity leaves: reference targets do not duplicate definition anchors" {
  let source_id = @diagnostic.SourceId("markdown-identity-reference-definition")
  let source = "[a][ref] [b][ref]\n\n[ref]: /url \"t\"\n"
  inspect(
    @debug.to_string(parsed_markdown_identity_leaves(source_id, source)),
    content=@debug.to_string([
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=0, end=17),
        MarkdownSemanticKey::Paragraph,
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=1, end=2),
        MarkdownSemanticKey::LinkLabel,
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=1, end=2),
        MarkdownSemanticKey::Text,
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=8, end=9),
        MarkdownSemanticKey::Text,
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=10, end=11),
        MarkdownSemanticKey::LinkLabel,
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=10, end=11),
        MarkdownSemanticKey::Text,
      ),
    ]),
  )
}

///|
test "MarkdownIR identity leaves: anchor parsed paragraph and list item payloads" {
  let source_id = @diagnostic.SourceId(
    "markdown-identity-paragraph-list-payloads",
  )
  inspect(
    @debug.to_string(parsed_markdown_identity_leaves(source_id, "text\n")),
    content=@debug.to_string([
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=0, end=4),
        MarkdownSemanticKey::Paragraph,
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=0, end=4),
        MarkdownSemanticKey::Text,
      ),
    ]),
  )
  inspect(
    @debug.to_string(parsed_markdown_identity_leaves(source_id, "- text\n")),
    content=@debug.to_string([
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=2, end=6),
        MarkdownSemanticKey::UnorderedListItem(false),
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=2, end=6),
        MarkdownSemanticKey::Paragraph,
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=2, end=6),
        MarkdownSemanticKey::Text,
      ),
    ]),
  )
  inspect(
    @debug.to_string(parsed_markdown_identity_leaves(source_id, "1. text\n")),
    content=@debug.to_string([
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=3, end=7),
        MarkdownSemanticKey::OrderedListItem(false),
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=3, end=7),
        MarkdownSemanticKey::Paragraph,
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=3, end=7),
        MarkdownSemanticKey::Text,
      ),
    ]),
  )
}

///|
test "MarkdownIR identity leaves: anchor parsed code payloads" {
  let source_id = @diagnostic.SourceId("markdown-identity-code-payloads")
  inspect(
    @debug.to_string(
      parsed_markdown_identity_leaves(source_id, "```rust\ncode\n```\n"),
    ),
    content=@debug.to_string([
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=8, end=12),
        MarkdownSemanticKey::CodeBlock("rust"),
      ),
    ]),
  )
  inspect(
    @debug.to_string(parsed_markdown_identity_leaves(source_id, "`span`\n")),
    content=@debug.to_string([
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=0, end=6),
        MarkdownSemanticKey::Paragraph,
      ),
      MarkdownIdentityLeaf::new(
        MarkdownIROrigin(start=1, end=5),
        MarkdownSemanticKey::InlineCode,
      ),
    ]),
  )
}

///|
fn parsed_markdown_ir(
  source_id : @diagnostic.SourceId,
  source : String,
) -> MarkdownIR raise {
  let (cst, _) = parse_cst(source_id, source)
  experimental_markdown_ir_from_syntax(
    source_id,
    @seam.SyntaxNode::from_cst(cst),
  )
}

///|
fn stable_markdown_identity_ids(
  leaves : Array[@projection.IdentifiedLeaf[MarkdownNodeId]],
) -> Array[String] {
  leaves.map(leaf => leaf.id.value)
}

///|
fn successful_identity_transition(
  source_id : @diagnostic.SourceId,
  initial_source : String,
  next_source : String,
  edit : TestEdit?,
) -> (Array[String], Array[String]) raise {
  let tracker = MarkdownProjectionIdentityTracker::new()
  let initial = tracker.realign_success(
    initial_source,
    parsed_markdown_ir(source_id, initial_source),
    None,
  )
  tracker.commit_success(initial_source, initial)
  let changes = edit.map(e => {
    test_edit_to_changes(initial_source, e, next_source)
  })
  let next = tracker.realign_success(
    next_source,
    parsed_markdown_ir(source_id, next_source),
    changes,
  )
  (stable_markdown_identity_ids(initial), stable_markdown_identity_ids(next))
}

///|
test "MarkdownIR identity tracker: formatting a link label preserves semantic identities" {
  let source_id = @diagnostic.SourceId("markdown-identity-format-link-label")
  let tracker = MarkdownProjectionIdentityTracker::new()
  let plain_source = "[plain](u)\n"
  let plain = tracker.realign_success(
    plain_source,
    parsed_markdown_ir(source_id, plain_source),
    None,
  )
  tracker.commit_success(plain_source, plain)
  let formatted_source = "[**plain**](u)\n"
  let formatted = tracker.realign_success(
    formatted_source,
    parsed_markdown_ir(source_id, formatted_source),
    None,
  )
  debug_inspect(
    stable_markdown_identity_ids(formatted),
    content="[\"markdown#0\", \"markdown#1\", \"markdown#2\", \"markdown#3\"]",
  )
}

///|
test "MarkdownIR identity tracker: changed link label receives a fresh id" {
  let source_id = @diagnostic.SourceId("markdown-identity-changed-link-label")
  let tracker = MarkdownProjectionIdentityTracker::new()
  let plain_source = "[plain](u)\n"
  let plain = tracker.realign_success(
    plain_source,
    parsed_markdown_ir(source_id, plain_source),
    None,
  )
  tracker.commit_success(plain_source, plain)
  let changed_source = "[changed](u)\n"
  let changed = tracker.realign_success(
    changed_source,
    parsed_markdown_ir(source_id, changed_source),
    None,
  )
  inspect(changed[1].id.value == "markdown#1", content="false")
}

///|
test "MarkdownIR identity tracker: surface rewrites preserve unchanged payload ids" {
  let source_id = @diagnostic.SourceId("markdown-identity-surface-rewrites")
  let (atx, setext) = successful_identity_transition(
    source_id,
    "# Title\n",
    "Title\n=====\n",
    Some(TestEdit::new(0, 8, 12)),
  )
  inspect(atx == setext, content="true")
  let (dash, star) = successful_identity_transition(
    source_id,
    "- item\n",
    "* item\n",
    Some(TestEdit::new(0, 1, 1)),
  )
  inspect(dash == star, content="true")
  let (backtick, tilde) = successful_identity_transition(
    source_id,
    "```\ncode\n```\n",
    "~~~\ncode\n~~~\n",
    None,
  )
  inspect(backtick.length() == tilde.length(), content="true")
  inspect(backtick == tilde, content="true")
}

///|
test "MarkdownIR identity tracker: distinct list payloads survive a surface rewrite" {
  let source_id = @diagnostic.SourceId(
    "markdown-identity-distinct-list-payloads",
  )
  let (dash, star) = successful_identity_transition(
    source_id,
    "- first\n- second\n",
    "* first\n* second\n",
    None,
  )
  inspect(dash == star, content="true")
}

///|
test "MarkdownIR identity tracker: sibling reorders reallocate moved payload ids" {
  let source_id = @diagnostic.SourceId("markdown-identity-sibling-reorder")
  let (before, after) = successful_identity_transition(
    source_id,
    "- first\n- second\n",
    "- second\n- first\n",
    None,
  )
  inspect(before[0] == after[0], content="false")
  inspect(before[0] == after[2], content="false")
  inspect(before[1] == after[1], content="false")
  inspect(before[1] == after[3], content="false")
}

///|
test "MarkdownIR identity tracker: duplicate list siblings remain ambiguous" {
  let source_id = @diagnostic.SourceId("markdown-identity-duplicate-siblings")
  let (dash, star) = successful_identity_transition(
    source_id,
    "- same\n* same\n",
    "* same\n- same\n",
    None,
  )
  for id in star {
    for previous_id in dash {
      inspect(id == previous_id, content="false")
    }
  }
}

///|
test "MarkdownIR identity matching: duplicate payloads remain ambiguous" {
  let origin = MarkdownIROrigin(start=0, end=1)
  let first = MarkdownIdentityCandidate::new(
    origin,
    MarkdownSemanticKey::Text,
    "first",
    None,
  )
  let second = MarkdownIdentityCandidate::new(
    origin,
    MarkdownSemanticKey::Text,
    "second",
    None,
  )
  let duplicate = MarkdownIdentityCandidate::new(
    origin,
    MarkdownSemanticKey::Text,
    "first",
    None,
  )
  inspect(
    markdown_matching_candidate_count([first, second], first, None),
    content="1",
  )
  inspect(
    markdown_matching_candidate_count([first, duplicate], first, None),
    content="2",
  )
}

///|
test "MarkdownIR identity tracker: semantic changes reset their owner" {
  let source_id = @diagnostic.SourceId("markdown-identity-semantic-changes")
  let (heading, deeper_heading) = successful_identity_transition(
    source_id,
    "# Title\n",
    "## Title\n",
    Some(TestEdit::new(1, 0, 1)),
  )
  inspect(heading[0] == deeper_heading[0], content="false")
  let (named_code, other_code) = successful_identity_transition(
    source_id,
    "```rust\ncode\n```\n",
    "```moonbit\ncode\n```\n",
    None,
  )
  inspect(named_code[0] == other_code[0], content="false")
  let (title, renamed) = successful_identity_transition(
    source_id,
    "# Title\n",
    "# Renamed\n",
    Some(TestEdit::new(2, 5, 7)),
  )
  inspect(title[0] == renamed[0], content="false")
  let (link_before, link_after) = successful_identity_transition(
    source_id,
    "[label](one)\n",
    "[label](two)\n",
    Some(TestEdit::new(8, 3, 3)),
  )
  inspect(link_before[1] == link_after[1], content="true")
  inspect(link_before[2] == link_after[2], content="false")
}

///|
test "MarkdownIR identity tracker: failed input retains the last-good baseline" {
  let source_id = @diagnostic.SourceId(
    "markdown-identity-failed-input-baseline",
  )
  let tracker = MarkdownProjectionIdentityTracker::new()
  let source = "# Title\n"
  let initial = tracker.realign_success(
    source,
    parsed_markdown_ir(source_id, source),
    None,
  )
  tracker.commit_success(source, initial)
  let malformed = "# Title\n["
  tracker.record_failed_input(
    malformed,
    Some(source),
    Some(test_edit_to_changes(source, TestEdit::new(8, 0, 1), malformed)),
  )
  let recovered = tracker.realign_success(
    source,
    parsed_markdown_ir(source_id, source),
    None,
  )
  inspect(
    stable_markdown_identity_ids(initial) ==
    stable_markdown_identity_ids(recovered),
    content="true",
  )
}

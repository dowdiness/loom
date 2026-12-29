// Inline parser for Markdown.
//
// Markdown delimiters (*, _, `, [) are ambiguous. One container-local analysis
// indexes code spans and confirmed links, then builds the emphasis plan. The
// parser emits that plan without speculative inline rescans, keeping matching
// linear while preserving literal source spelling for unmatched runs.

///|
/// True when the current token ends an inline run: block markers, newlines,
/// blank lines, or EOF. Inline parsers check this to know when to stop.
fn is_inline_end(token : @token.Token) -> Bool {
  is_block_boundary(token) || token is Newline || token == EOF
}

///|
fn token_is_inline_block_boundary(token : @token.Token) -> Bool {
  match token {
    OrderedListMarker(_) => token_breaks_paragraph_after_newline(token)
    _ => is_block_boundary(token)
  }
}

///|
fn token_is_inline_end(token : @token.Token) -> Bool {
  token_is_inline_block_boundary(token) || token is Newline
}

///|
priv struct CodeSpanDelimiterIndex {
  eligible_openers : Map[Int32, Bool]
  successors : Map[Int32, Int32]
  mut has_angle_open : Bool
}

///|
priv struct InlineDelimiterPlanCursor {
  events : ReadOnlyArray[@delimiter.DelimiterPlanEvent]
  mut event_index : Int32
  mut emphasis_depth : Int32
  decisions : InlineDecisionIndex
}

///|
fn delimiter_neighbor_from_char(ch : Char?) -> @delimiter.DelimiterNeighbor {
  match ch {
    None => @delimiter.DelimiterWhitespace
    Some(ch) if @unicode.is_commonmark_unicode_whitespace(ch) =>
      @delimiter.DelimiterWhitespace
    Some(ch) if @unicode.is_unicode_punctuation_or_symbol(ch) =>
      @delimiter.DelimiterPunctuationOrSymbol
    Some(_) => @delimiter.DelimiterOther
  }
}

///|
fn first_char_in_inline_text(text : StringView) -> Char? {
  for ch in text {
    return Some(ch)
  }
  None
}

///|
fn last_char_in_inline_text(text : StringView) -> Char? {
  let mut last = None
  for ch in text {
    last = Some(ch)
  }
  last
}

///|
#derive(Eq)
priv enum InlineAnalysisTokenKind {
  AnalysisAsterisk
  AnalysisUnderscore
  AnalysisBacktick
  AnalysisLeftBracket
  AnalysisRightBracket
  AnalysisLeftParen
  AnalysisRightParen
  AnalysisAngleOpen
  AnalysisAngleClose
  AnalysisLineBoundary
  AnalysisOther
}

///|
priv struct InlineAnalysisToken {
  kind : InlineAnalysisTokenKind
  // Borrowed from the parser's immutable source for this analysis pass.
  text : StringView
  start : Int32
  end : Int32
  first : Char?
  last : Char?
  ends_with_odd_backslashes : Bool
}

///|
priv struct InlineLinkDelimiterIndex {
  candidates : Array[InlineLinkCandidate]
  autolinks : InlineAutolinkIndex?
  candidate_by_opener : Map[Int32, Int32]
  candidate_by_suffix : Map[Int32, Int32]
  candidate_by_label_closer : Map[Int32, Int32]
  reference_openers : Set[Int32]
  code_conflict_closers : Set[Int32]
  code_conflict_parens : Set[Int32]
}

///|
priv enum InlineLinkSyntacticForm {
  InlineTargetForm
  FullReferenceForm
  CollapsedReferenceForm
}

///|
priv struct InlineBracketFrame {
  index : Int32
  code_conflict_generation : Int32
}

///|
priv struct InlineBracketMatch {
  closer_index : Int32
  code_conflict : Bool
}

///|
priv enum InlineLinkCandidateDisposition {
  ValidLinkDisposition
  LiteralLinkDisposition
}

///|
priv struct InlineLinkCandidate {
  opener_start : Int32
  label_closer_start : Int32
  suffix_start : Int32
  suffix_end : Int32
  form : InlineLinkSyntacticForm
  mut disposition : InlineLinkCandidateDisposition
  is_image : Bool
  mut active : Bool
}

///|
priv struct InlineAutolinkCandidate {
  kind : @inline_angle.InlineAngleKind
  start : Int32
  end : Int32
  mut active : Bool
}

///|
priv struct InlineAutolinkIndex {
  // Source-ordered; lookup uses binary search and keeps conflict deactivation
  // local to the candidate array instead of maintaining a parallel hash map.
  candidates : Array[InlineAutolinkCandidate]
}

///|
priv struct InlineLinkLabelFrame {
  candidate_index : Int32
  mut contains_qualifying_descendant : Bool
}

///|
fn register_inline_link_candidate(
  links : InlineLinkDelimiterIndex,
  candidate : InlineLinkCandidate,
) -> Unit {
  links.candidates.push(candidate)
}

///|
fn inline_link_candidate_is_image(
  tokens : Array[InlineAnalysisToken],
  opener_index : Int32,
) -> Bool {
  guard opener_index > 0 else { return false }
  let previous = tokens[opener_index - 1]
  previous.end == tokens[opener_index].start &&
  previous.last == Some('!') &&
  previous.text.has_suffix("!") &&
  !previous.ends_with_odd_backslashes
}

///|
/// Close one source-nested label frame and propagate whether it contains a
/// valid non-image descendant to its enclosing candidate. The label brackets
/// are matched by the analysis stack, so candidates form properly nested
/// intervals even when destinations contain malformed crossing text.
fn close_inline_link_label_frame(
  links : InlineLinkDelimiterIndex,
  stack : Array[InlineLinkLabelFrame],
  frame : InlineLinkLabelFrame,
) -> Unit {
  let candidate_index = frame.candidate_index
  let candidate = links.candidates[candidate_index]
  if frame.contains_qualifying_descendant &&
    candidate.active &&
    !candidate.is_image {
    links.candidates[candidate_index].disposition = LiteralLinkDisposition
  }
  let finalized = links.candidates[candidate_index]
  let qualifies = finalized.active &&
    !finalized.is_image &&
    finalized.disposition is ValidLinkDisposition
  if frame.contains_qualifying_descendant || qualifies {
    match stack.last() {
      Some(parent) => parent.contains_qualifying_descendant = true
      None => ()
    }
  }
}

///|
/// Drop the links that would cross a span the parser emits whole, since nodes
/// have to nest. The sweep meets spans in the order the parser emits them. Code,
/// inline HTML and autolinks win over the labels and malformed targets they
/// overlap. A link wins over the labels around it that end in its target,
/// because its own label closed first, unless its target is malformed and hence
/// only text.
fn drop_crossing_links(
  links : InlineLinkDelimiterIndex,
  tokens : Array[InlineAnalysisToken],
  code_delimiters : CodeSpanDelimiterIndex,
  literal_openers : Set[Int32],
) -> Unit {
  let drop = (link : InlineLinkCandidate) => {
    link.active = false
    mark_inline_link_candidate_literal_boundaries(links, link, literal_openers)
  }
  // Links whose label is open, innermost last.
  let open : Array[InlineLinkCandidate] = []
  // Links whose opener is part of another span. They are text already, and must
  // go only if their label ends in plain sight.
  let hidden : Array[InlineLinkCandidate] = []
  let mut span_end = 0
  let mut cursor = 0
  for index, token in tokens {
    let offset = token.start
    if links.candidates.get(cursor) is Some(link) && link.opener_start == offset {
      cursor += 1
      if link.active {
        (if offset < span_end { hidden } else { open }).push(link)
      }
    }
    guard offset >= span_end else { continue }
    while hidden.last() is Some(link) && link.label_closer_start <= offset {
      ignore(hidden.pop())
      if link.label_closer_start == offset {
        drop(link)
      }
    }
    if inline_autolink_candidate_for_opener(links, offset) is Some(angle) {
      span_end = angle.end
    } else if analysis_code_closer_index(tokens, index, code_delimiters)
      is Some(closer) {
      span_end = tokens[closer].end
    }
    while open.last() is Some(link) && link.label_closer_start < span_end {
      ignore(open.pop())
      drop(link)
    }
    guard open.last() is Some(link) && link.label_closer_start == offset else {
      continue
    }
    ignore(open.pop())
    let is_literal = link.disposition is LiteralLinkDisposition
    if is_literal &&
      links.autolinks is Some(autolinks) &&
      inline_autolink_spans(autolinks, link.suffix_end) {
      drop(link)
    }
    while link.active &&
          open.last() is Some(outer) &&
          outer.label_closer_start < link.suffix_end {
      if is_literal {
        drop(link)
      } else {
        ignore(open.pop())
        drop(outer)
      }
    }
    if link.active {
      span_end = link.suffix_end
    }
  }
}

///|
/// Select candidates with one source sweep. Destination intervals are
/// converted to start/end coverage deltas so malformed crossing intervals are
/// handled without relying on a nesting assumption. Candidate labels are
/// properly nested, allowing a single stack to propagate valid descendants.
fn finalize_inline_link_candidates(
  links : InlineLinkDelimiterIndex,
  tokens : Array[InlineAnalysisToken],
  code_delimiters : CodeSpanDelimiterIndex,
  bracket_matches : Map[Int32, InlineBracketMatch],
  literal_openers : Set[Int32],
) -> Unit {
  let destination_starts : Map[Int32, Int32] = Map([])
  let destination_ends : Map[Int32, Int32] = Map([])
  for candidate in links.candidates {
    destination_starts[candidate.suffix_start] = destination_starts
      .get(candidate.suffix_start)
      .unwrap_or(0) +
      1
    destination_ends[candidate.suffix_end] = destination_ends
      .get(candidate.suffix_end)
      .unwrap_or(0) +
      1
  }
  let mut destination_coverage = 0
  let mut candidate_cursor = 0
  for token in tokens {
    let offset = token.start
    // A suffix is half-open: an opener at its end is outside the destination,
    // while an opener at its start is inside it.
    destination_coverage = destination_coverage -
      destination_ends.get(offset).unwrap_or(0)
    destination_coverage = destination_coverage +
      destination_starts.get(offset).unwrap_or(0)
    while candidate_cursor < links.candidates.length() &&
          links.candidates[candidate_cursor].opener_start == offset {
      links.candidates[candidate_cursor].active = links.candidates[candidate_cursor].active &&
        destination_coverage == 0
      candidate_cursor = candidate_cursor + 1
    }
  }
  guard candidate_cursor == links.candidates.length() else {
    abort("link candidate opener lies outside its analysis token stream")
  }
  drop_crossing_links(links, tokens, code_delimiters, literal_openers)

  let label_stack : Array[InlineLinkLabelFrame] = []
  for candidate_index = 0
      candidate_index < links.candidates.length()
      candidate_index = candidate_index + 1 {
    let opener = links.candidates[candidate_index].opener_start
    while label_stack.length() > 0 {
      let frame = label_stack.last().unwrap()
      if links.candidates[frame.candidate_index].label_closer_start > opener {
        break
      }
      let closed = label_stack.pop().unwrap()
      close_inline_link_label_frame(links, label_stack, closed)
    }
    label_stack.push({ candidate_index, contains_qualifying_descendant: false, })
  }
  while label_stack.pop() is Some(frame) {
    close_inline_link_label_frame(links, label_stack, frame)
  }

  for index = 0; index < links.candidates.length(); index = index + 1 {
    let candidate = links.candidates[index]
    if candidate.active {
      links.candidate_by_opener[candidate.opener_start] = index
      links.candidate_by_suffix[candidate.suffix_start] = index
      links.candidate_by_label_closer[candidate.label_closer_start] = index
    }
  }

  // A code span may make a matched bracket pair literal even though the
  // opener was eventually popped by a visible closer. Defer both endpoint
  // marks until active candidates have claimed their pair; otherwise a later
  // valid link candidate must remain visible to the parser.
  for opener_index, bracket_match in bracket_matches {
    let opener_start = tokens[opener_index].start
    if links.candidate_by_opener.get(opener_start) is None {
      if bracket_match.code_conflict {
        let closer_start = tokens[bracket_match.closer_index].start
        links.code_conflict_closers.insert(closer_start)
      } else if !literal_openers.contains(opener_start) {
        links.reference_openers.insert(opener_start)
      }
    }
  }
}

///|
fn inline_link_candidate_for_opener(
  links : InlineLinkDelimiterIndex,
  opener_start : Int32,
) -> InlineLinkCandidate? {
  links.candidate_by_opener
  .get(opener_start)
  .map(index => links.candidates[index])
}

///|
fn inline_link_candidate_for_label_closer(
  links : InlineLinkDelimiterIndex,
  label_closer_start : Int32,
) -> InlineLinkCandidate? {
  links.candidate_by_label_closer
  .get(label_closer_start)
  .map(index => links.candidates[index])
}

///|
fn inline_link_candidate_for_suffix(
  links : InlineLinkDelimiterIndex,
  suffix_start : Int32,
) -> InlineLinkCandidate? {
  links.candidate_by_suffix
  .get(suffix_start)
  .map(index => links.candidates[index])
}

///|
fn inline_autolink_candidate_index_for_opener(
  autolinks : InlineAutolinkIndex,
  opener_start : Int32,
) -> Int32? {
  match
    autolinks.candidates[:].binary_search_by(candidate => {
      candidate.start.compare(opener_start)
    }) {
    Ok(index) if autolinks.candidates[index].active => Some(index)
    _ => None
  }
}

///|
/// Whether an active autolink or inline HTML starts before `offset` and ends
/// after it.
fn inline_autolink_spans(
  autolinks : InlineAutolinkIndex,
  offset : Int32,
) -> Bool {
  match
    autolinks.candidates[:].binary_search_by(candidate => {
      candidate.start.compare(offset)
    }) {
    Err(index) if index > 0 => {
      let candidate = autolinks.candidates[index - 1]
      candidate.active && candidate.end > offset
    }
    _ => false
  }
}

///|
fn inline_autolink_candidate_at(
  autolinks : InlineAutolinkIndex,
  opener_start : Int32,
) -> InlineAutolinkCandidate? {
  inline_autolink_candidate_index_for_opener(autolinks, opener_start).map(index => {
    autolinks.candidates[index]
  })
}

///|
fn inline_autolink_candidate_for_opener(
  links : InlineLinkDelimiterIndex,
  opener_start : Int32,
) -> InlineAutolinkCandidate? {
  links.autolinks.bind(autolinks => {
    inline_autolink_candidate_at(autolinks, opener_start)
  })
}

///|
fn inline_analysis_token_kind(
  token : @token.Token,
  text : StringView,
) -> InlineAnalysisTokenKind {
  match token {
    Star => AnalysisAsterisk
    Underscore => AnalysisUnderscore
    Backtick => AnalysisBacktick
    LeftBracket => AnalysisLeftBracket
    RightBracket => AnalysisRightBracket
    LeftParen => AnalysisLeftParen
    RightParen => AnalysisRightParen
    Text(_) if text == "<" => AnalysisAngleOpen
    Text(_) if text == ">" => AnalysisAngleClose
    _ => AnalysisOther
  }
}

///|
/// True only when a token can be committed directly as `@syntax.TextToken` without
/// running inline delimiter/link indexing. `LeftBracket` is included because
/// it can only become a link or reference opener if a later `RightBracket`
/// appears, which forces backtracking to the indexed pass.
fn inline_token_is_plain_text(ctx : Ctx, token : @token.Token) -> Bool {
  match token {
    LeftBracket | Indentation(_) => true
    OrderedListMarker(_) => true
    Text(_) => {
      let text = ctx.current_text()
      text != "<" && text != ">"
    }
    _ => false
  }
}

///|
fn try_parse_plain_inline_container(
  ctx : Ctx,
  decide : () -> TextLineDecision,
) -> TextLineDecision? {
  ctx.try_parse(fn() raise @loom.Backtrack {
    while true {
      while !token_is_inline_end(ctx.peek()) {
        let token = ctx.peek()
        if !inline_token_is_plain_text(ctx, token) {
          raise @loom.Backtrack
        }
        ctx.bump(kind=@syntax.TextToken)
      }
      if at_line_break(ctx) {
        match decide() {
          Continue(line) => line.apply(ctx)
          stop => return stop
        }
      } else {
        return Stop
      }
    } nobreak {
      Stop
    }
  })
}

///|
fn collect_inline_analysis_tokens(
  ctx : Ctx,
  continue_line : () -> Bool,
) -> Array[InlineAnalysisToken] {
  let tokens : Array[InlineAnalysisToken] = []
  while true {
    while !token_is_inline_end(ctx.peek()) {
      let token = ctx.peek()
      let range = ctx.current_range()
      let text = ctx.current_text()
      let kind = inline_analysis_token_kind(token, text)
      tokens.push({
        kind,
        text,
        start: range.start.value,
        end: range.end.value,
        first: first_char_in_inline_text(text),
        last: last_char_in_inline_text(text),
        ends_with_odd_backslashes: token is Text(_) &&
        @line_metrics.text_ends_with_odd_backslashes(text),
      })
      ctx.bump(kind=@syntax.TextToken)
    }
    if at_line_break(ctx) {
      let boundary_start = ctx.current_range().start.value
      if continue_line() {
        let next_start = ctx.current_range().start.value
        tokens.push({
          kind: AnalysisLineBoundary,
          text: "\n",
          start: boundary_start,
          end: next_start,
          first: Some('\n'),
          last: Some('\n'),
          ends_with_odd_backslashes: false,
        })
      } else {
        break
      }
    } else {
      break
    }
  }
  tokens
}

///|
fn source_view_is_line_ending(view : StringView) -> Bool {
  (
    view.length() == 1 &&
    (
      view.code_unit_at(0).to_int() == 0x0A ||
      view.code_unit_at(0).to_int() == 0x0D
    )
  ) ||
  (
    view.length() == 2 &&
    view.code_unit_at(0).to_int() == 0x0D &&
    view.code_unit_at(1).to_int() == 0x0A
  )
}

///|
/// Return a direct view only when every analysis token is an exact continuation
/// in one backing source. A normalized line-boundary fact is accepted only when
/// its absolute span contains exactly LF, CRLF, or CR; container prefixes make
/// that span wider and deliberately select fallback reconstruction.
fn contiguous_inline_analysis_source(
  tokens : Array[InlineAnalysisToken],
) -> (StringView, Int32)? {
  guard tokens.length() > 0 else { return None }
  let first = tokens[0]
  guard first.kind != AnalysisLineBoundary else { return None }
  let backing = first.text.data()
  let source_start = first.start
  let mut expected_start = source_start
  for token in tokens {
    guard token.start == expected_start else { return None }
    if token.kind == AnalysisLineBoundary {
      guard source_view_is_line_ending(
        backing.unsafe_view(start=token.start, end=token.end),
      ) else {
        return None
      }
    } else {
      guard token.text.start_offset() == token.start &&
        token.text.length() == token.end - token.start &&
        physical_equal(token.text.data(), backing) else {
        return None
      }
    }
    expected_start = token.end
  }
  Some(
    (backing.unsafe_view(start=source_start, end=expected_start), source_start),
  )
}

///|
fn index_inline_autolinks(
  tokens : Array[InlineAnalysisToken],
  code_delimiters : CodeSpanDelimiterIndex,
) -> InlineAutolinkIndex {
  let has_exposed_angle = tokens.any(token => token.kind == AnalysisAngleOpen)
  let raw_candidates : Array[InlineAutolinkCandidate] = []
  let contiguous_source = if has_exposed_angle {
    contiguous_inline_analysis_source(tokens)
  } else {
    None
  }
  let logical_starts : Array[Int32] = []
  let logical_ends : Array[Int32] = []
  let reconstructed_source = if has_exposed_angle && contiguous_source is None {
    let buf = StringBuilder::StringBuilder()
    let mut logical_end = 0
    for token in tokens {
      logical_starts.push(logical_end)
      buf.write_stringview(token.text)
      logical_end = logical_end + token.text.length()
      logical_ends.push(logical_end)
    }
    buf.to_string()
  } else {
    ""
  }
  let source = match contiguous_source {
    Some((view, _)) => view
    None => reconstructed_source[:]
  }
  let delimiter_index = if has_exposed_angle {
    Some(@inline_angle.build_inline_angle_delimiter_index(source))
  } else {
    None
  }
  for index, token in tokens {
    let logical_start = match contiguous_source {
      Some((_, source_start)) => token.start - source_start
      None => logical_starts[index]
    }
    let candidate = match token.kind {
      AnalysisAngleOpen =>
        match
          @inline_angle.classify_inline_angle_at(
            source,
            logical_start,
            delimiter_index?,
          ) {
          Some({ kind, end, }) => {
            let absolute_end = match contiguous_source {
              Some((_, source_start)) => Some(source_start + end)
              None =>
                match logical_ends[:].binary_search(end) {
                  Ok(end_index) => Some(tokens[end_index].end)
                  Err(_) => None
                }
            }
            absolute_end.map(absolute_end => {
              (
                { kind, start: token.start, end: absolute_end, active: true, } :
                InlineAutolinkCandidate)
            })
          }
          None => None
        }
      _ => None
    }
    match candidate {
      Some(candidate) => raw_candidates.push(candidate)
      None => ()
    }
  }
  let candidates : Array[InlineAutolinkCandidate] = []
  let mut raw_index = 0
  let mut index = 0
  while index < tokens.length() {
    while raw_index < raw_candidates.length() &&
          raw_candidates[raw_index].start < tokens[index].start {
      raw_index = raw_index + 1
    }
    if raw_index < raw_candidates.length() &&
      raw_candidates[raw_index].start == tokens[index].start {
      let candidate = raw_candidates[raw_index]
      raw_index = raw_index + 1
      candidates.push(candidate)
      while index < tokens.length() && tokens[index].end <= candidate.end {
        if tokens[index].kind == AnalysisBacktick {
          code_delimiters.eligible_openers[tokens[index].start] = false
        }
        index = index + 1
      }
    } else {
      match analysis_code_closer_index(tokens, index, code_delimiters) {
        Some(closer) => index = closer + 1
        None => index = index + 1
      }
    }
  }
  { candidates, }
}

///|
fn analysis_code_closer_index(
  tokens : Array[InlineAnalysisToken],
  index : Int32,
  code_delimiters : CodeSpanDelimiterIndex,
) -> Int32? {
  let token = tokens[index]
  guard token.kind == AnalysisBacktick &&
    code_delimiters.eligible_openers.get(token.start).unwrap_or(false) &&
    code_delimiters.successors.get(token.start) is Some(closer_start) else {
    return None
  }
  for i = index + 1; i < tokens.length(); i = i + 1 {
    if tokens[i].start == closer_start {
      return Some(i)
    }
  }
  abort("code delimiter index points outside its inline container")
}

///|
priv enum InlineDestinationBoundary {
  Complete(Int32)
  Literal(Int32)
}

///|
priv struct InlineDestinationFrame {
  opener : Int32
  mut prefix_pending : Bool
  mut in_angle : Bool
  mut angle_seen : Bool
  mut angle_line_break : Bool
  mut escaped : Bool
  mut content_seen : Bool
  mut nested_paren_count : Int32
  mut has_backtick : Bool
  mut literal_queued : Bool
  mut closed : Bool
}

///|
fn queue_inline_destination_literal_if_eligible(
  frames : Array[InlineDestinationFrame],
  frame_index : Int32,
  queued : Array[Int32],
) -> Unit {
  let frame = frames[frame_index]
  if !frame.literal_queued &&
    frame.content_seen &&
    frame.prefix_pending == false &&
    (frame.angle_seen || frame.nested_paren_count >= 2) &&
    !frame.has_backtick {
    frame.literal_queued = true
    queued.push(frame_index)
  }
}

///|
/// Index every destination-looking parenthesis with one forward stack pass.
/// The result is local syntax analysis; the persistent candidate arena stores
/// only the selected opener/label/suffix disposition.
fn index_inline_destinations(
  tokens : Array[InlineAnalysisToken],
) -> Map[Int32, InlineDestinationBoundary] {
  let boundaries : Map[Int32, InlineDestinationBoundary] = Map([])
  let frames : Array[InlineDestinationFrame] = []
  let open_frames : Array[Int32] = []
  let queued_frames : Array[Int32] = []
  let mut previous_end = 0
  for index = 0; index < tokens.length(); index = index + 1 {
    let token = tokens[index]
    if token.kind == AnalysisLineBoundary {
      match open_frames.last() {
        Some(frame_index) if frames[frame_index].in_angle =>
          frames[frame_index].angle_line_break = true
        _ => ()
      }
      while queued_frames.pop() is Some(frame_index) {
        let frame = frames[frame_index]
        if !frame.closed &&
          frame.content_seen &&
          frame.prefix_pending == false &&
          (frame.angle_seen || frame.nested_paren_count >= 2) &&
          !frame.has_backtick &&
          boundaries.get(frame.opener) is None {
          boundaries[frame.opener] = Literal(previous_end)
        }
      }
      previous_end = token.start
      continue
    }
    previous_end = token.end
    match token.kind {
      AnalysisLeftParen =>
        match open_frames.last() {
          Some(parent_index) if frames[parent_index].in_angle => ()
          Some(parent_index) => {
            let parent = frames[parent_index]
            parent.prefix_pending = false
            parent.content_seen = true
            parent.nested_paren_count = parent.nested_paren_count + 1
            queue_inline_destination_literal_if_eligible(
              frames, parent_index, queued_frames,
            )
            let frame_index = frames.length()
            frames.push({
              opener: index,
              prefix_pending: true,
              in_angle: false,
              angle_seen: false,
              angle_line_break: false,
              escaped: false,
              content_seen: false,
              nested_paren_count: 0,
              has_backtick: false,
              literal_queued: false,
              closed: false,
            })
            open_frames.push(frame_index)
          }
          None => {
            let frame_index = frames.length()
            frames.push({
              opener: index,
              prefix_pending: true,
              in_angle: false,
              angle_seen: false,
              angle_line_break: false,
              escaped: false,
              content_seen: false,
              nested_paren_count: 0,
              has_backtick: false,
              literal_queued: false,
              closed: false,
            })
            open_frames.push(frame_index)
          }
        }
      AnalysisRightParen =>
        match open_frames.last() {
          Some(frame_index) if frames[frame_index].in_angle => ()
          Some(_) =>
            match open_frames.pop() {
              Some(closed_index) => {
                let closed = frames[closed_index]
                closed.closed = true
                boundaries[closed.opener] = if closed.angle_line_break {
                  Literal(token.end)
                } else {
                  Complete(index)
                }
                match open_frames.last() {
                  Some(parent_index) => {
                    let parent = frames[parent_index]
                    let nested_count = closed.nested_paren_count + 1
                    if parent.nested_paren_count < nested_count {
                      parent.nested_paren_count = nested_count
                    }
                    parent.angle_seen = parent.angle_seen || closed.angle_seen
                    parent.has_backtick = parent.has_backtick ||
                      closed.has_backtick
                    queue_inline_destination_literal_if_eligible(
                      frames, parent_index, queued_frames,
                    )
                  }
                  None => ()
                }
              }
              None => ()
            }
          None => ()
        }
      _ =>
        match open_frames.last() {
          Some(frame_index) => {
            let frame = frames[frame_index]
            if token.kind == AnalysisBacktick {
              frame.has_backtick = true
            }
            for ch in token.text {
              if frame.in_angle {
                if ch == '\n' || ch == '\r' {
                  frame.angle_line_break = true
                }
                if frame.escaped {
                  frame.escaped = false
                } else if ch == '\\' {
                  frame.escaped = true
                } else if ch == '>' {
                  frame.in_angle = false
                }
                continue
              }
              if frame.prefix_pending {
                match ch {
                  ' ' | '\t' | '\r' => continue
                  _ => {
                    frame.prefix_pending = false
                    frame.content_seen = true
                    if ch == '<' {
                      frame.in_angle = true
                      frame.angle_seen = true
                    }
                  }
                }
              }
            }
            queue_inline_destination_literal_if_eligible(
              frames, frame_index, queued_frames,
            )
          }
          None => ()
        }
    }
  }
  while queued_frames.pop() is Some(frame_index) {
    let frame = frames[frame_index]
    if !frame.closed &&
      frame.content_seen &&
      frame.prefix_pending == false &&
      (frame.angle_seen || frame.nested_paren_count >= 2) &&
      !frame.has_backtick &&
      boundaries.get(frame.opener) is None {
      boundaries[frame.opener] = Literal(previous_end)
    }
  }
  for frame_index in open_frames {
    let frame = frames[frame_index]
    if frame.content_seen &&
      frame.prefix_pending == false &&
      (frame.angle_seen || frame.nested_paren_count >= 2) &&
      !frame.has_backtick &&
      boundaries.get(frame.opener) is None {
      boundaries[frame.opener] = Literal(previous_end)
    }
  }
  boundaries
}

///|
fn inline_analysis_token_is_spaces(token : InlineAnalysisToken) -> Bool {
  token.kind == AnalysisOther &&
  token.text.length() > 0 &&
  token.text.all(fn(ch) { ch == ' ' || ch == '\t' })
}

///|
fn inline_link_target_disposition(
  tokens : Array[InlineAnalysisToken],
  content_start : Int32,
  content_end : Int32,
) -> InlineLinkCandidateDisposition {
  let mut first_content = content_start
  while first_content < content_end &&
        inline_analysis_token_is_spaces(tokens[first_content]) {
    first_content = first_content + 1
  }
  guard first_content < content_end && tokens[first_content].first == Some('<') else {
    return ValidLinkDisposition
  }
  let buf = StringBuilder::StringBuilder()
  for index = content_start; index < content_end; index = index + 1 {
    buf.write_stringview(tokens[index].text)
  }
  if @link_syntax.scan_inline_link_target(buf.to_string()) is Some(_) {
    ValidLinkDisposition
  } else {
    LiteralLinkDisposition
  }
}

///|
fn index_inline_links(
  tokens : Array[InlineAnalysisToken],
  code_delimiters : CodeSpanDelimiterIndex,
) -> InlineLinkDelimiterIndex {
  let bracket_matches : Map[Int32, InlineBracketMatch] = Map([])
  let bracket_stack : Array[InlineBracketFrame] = []
  // A bracket opened before an opaque code span containing `]` cannot form a
  // valid reference label with a later closer. A generation counter records
  // that conflict in O(1) per code span without walking open brackets; only
  // matched, non-conflicting openers are admitted to `reference_openers`.
  let reference_openers : Set[Int32] = Set([])
  let code_conflict_closers : Set[Int32] = Set([])
  let code_conflict_parens : Set[Int32] = Set([])
  let autolinks = if code_delimiters.has_angle_open {
    Some(index_inline_autolinks(tokens, code_delimiters))
  } else {
    None
  }
  let mut code_conflict_generation = 0
  let mut index = 0
  while index < tokens.length() {
    match analysis_code_closer_index(tokens, index, code_delimiters) {
      Some(closer) => {
        let mut contains_right_bracket = false
        for code_index = index + 1
            code_index < closer
            code_index = code_index + 1 {
          if tokens[code_index].kind == AnalysisRightBracket {
            contains_right_bracket = true
            break
          }
        }
        if contains_right_bracket && bracket_stack.length() > 0 {
          code_conflict_generation = code_conflict_generation + 1
          if closer + 1 < tokens.length() &&
            tokens[closer + 1].kind == AnalysisRightParen {
            code_conflict_parens.insert(tokens[closer + 1].start)
          }
        }
        index = closer + 1
      }
      None => {
        match tokens[index].kind {
          AnalysisLineBoundary => ()
          AnalysisLeftBracket =>
            bracket_stack.push({ index, code_conflict_generation, })
          AnalysisRightBracket =>
            match bracket_stack.pop() {
              Some(opener) => {
                let code_conflict = opener.code_conflict_generation <
                  code_conflict_generation
                bracket_matches[opener.index] = {
                  closer_index: index,
                  code_conflict,
                }
              }
              None => ()
            }
          _ => ()
        }
        index = index + 1
      }
    }
  }
  let links : InlineLinkDelimiterIndex = {
    candidates: [],
    autolinks,
    candidate_by_opener: Map([]),
    candidate_by_suffix: Map([]),
    candidate_by_label_closer: Map([]),
    reference_openers,
    code_conflict_closers,
    code_conflict_parens,
  }
  if bracket_matches.is_empty() {
    return links
  }
  let destination_boundaries = index_inline_destinations(tokens)
  index = 0
  while index < tokens.length() {
    match analysis_code_closer_index(tokens, index, code_delimiters) {
      Some(closer) => index = closer + 1
      None => {
        match tokens[index].kind {
          AnalysisLeftBracket =>
            match bracket_matches.get(index) {
              Some(label_match) => {
                let label_closer = label_match.closer_index
                let after_label = label_closer + 1
                if after_label < tokens.length() &&
                  tokens[after_label].kind == AnalysisLeftParen {
                  match destination_boundaries.get(after_label) {
                    Some(Complete(destination_end)) =>
                      register_inline_link_candidate(links, {
                        opener_start: tokens[index].start,
                        label_closer_start: tokens[label_closer].start,
                        suffix_start: tokens[after_label].start,
                        suffix_end: tokens[destination_end].end,
                        form: InlineTargetForm,
                        disposition: inline_link_target_disposition(
                          tokens,
                          after_label + 1,
                          destination_end,
                        ),
                        is_image: inline_link_candidate_is_image(tokens, index),
                        active: true,
                      })
                    Some(Literal(literal_end)) =>
                      register_inline_link_candidate(links, {
                        opener_start: tokens[index].start,
                        label_closer_start: tokens[label_closer].start,
                        suffix_start: tokens[after_label].start,
                        suffix_end: literal_end,
                        form: InlineTargetForm,
                        disposition: LiteralLinkDisposition,
                        is_image: inline_link_candidate_is_image(tokens, index),
                        active: true,
                      })
                    None => ()
                  }
                } else if after_label < tokens.length() &&
                  tokens[after_label].kind == AnalysisLeftBracket &&
                  bracket_matches.get(after_label) is Some(reference_match) {
                  let reference_closer = reference_match.closer_index
                  let form = if reference_closer == after_label + 1 {
                    CollapsedReferenceForm
                  } else {
                    FullReferenceForm
                  }
                  register_inline_link_candidate(links, {
                    opener_start: tokens[index].start,
                    label_closer_start: tokens[label_closer].start,
                    suffix_start: tokens[after_label].start,
                    suffix_end: tokens[reference_closer].end,
                    form,
                    disposition: ValidLinkDisposition,
                    is_image: inline_link_candidate_is_image(tokens, index),
                    active: true,
                  })
                } else {
                  let mut separated = after_label
                  while separated < tokens.length() &&
                        inline_analysis_token_is_spaces(tokens[separated]) {
                    separated = separated + 1
                  }
                  if separated > after_label &&
                    separated < tokens.length() &&
                    tokens[separated].kind == AnalysisLeftParen {
                    match destination_boundaries.get(separated) {
                      Some(boundary) => {
                        let suffix_end = match boundary {
                          Complete(destination_end) =>
                            tokens[destination_end].end
                          Literal(destination_end) => destination_end
                        }
                        register_inline_link_candidate(links, {
                          opener_start: tokens[index].start,
                          label_closer_start: tokens[label_closer].start,
                          suffix_start: tokens[separated].start,
                          suffix_end,
                          form: InlineTargetForm,
                          disposition: LiteralLinkDisposition,
                          is_image: inline_link_candidate_is_image(
                            tokens, index,
                          ),
                          active: true,
                        })
                      }
                      None => ()
                    }
                  }
                }
              }
              None => ()
            }
          _ => ()
        }
        index = index + 1
      }
    }
  }
  let literal_openers : Set[Int32] = Set([])
  resolve_inline_autolink_link_conflicts(links, tokens, literal_openers)
  finalize_inline_link_candidates(
    links, tokens, code_delimiters, bracket_matches, literal_openers,
  )
  links
}

///|
fn mark_inline_link_candidate_literal_boundaries(
  links : InlineLinkDelimiterIndex,
  candidate : InlineLinkCandidate,
  literal_openers : Set[Int32],
) -> Unit {
  literal_openers.insert(candidate.opener_start)
  links.code_conflict_closers.insert(candidate.label_closer_start)
  match candidate.form {
    InlineTargetForm => {
      links.code_conflict_parens.insert(candidate.suffix_start)
      links.code_conflict_parens.insert(candidate.suffix_end - 1)
    }
    FullReferenceForm | CollapsedReferenceForm => {
      literal_openers.insert(candidate.suffix_start)
      links.code_conflict_closers.insert(candidate.suffix_end - 1)
    }
  }
}

///|
fn resolve_inline_autolink_link_conflicts(
  links : InlineLinkDelimiterIndex,
  tokens : Array[InlineAnalysisToken],
  literal_openers : Set[Int32],
) -> Unit {
  guard links.autolinks is Some(autolinks) else { return }
  guard links.candidates.length() > 0 else { return }
  let destination_starts : Map[Int32, Int32] = Map([])
  let destination_ends : Map[Int32, Int32] = Map([])
  let literal_destination_starts : Map[Int32, Int32] = Map([])
  let literal_destination_ends : Map[Int32, Int32] = Map([])
  let candidate_by_opener : Map[Int32, Int32] = Map([])
  let candidate_by_label_closer : Map[Int32, Int32] = Map([])
  for index, candidate in links.candidates {
    match candidate.disposition {
      ValidLinkDisposition => {
        destination_starts[candidate.suffix_start] = destination_starts
          .get(candidate.suffix_start)
          .unwrap_or(0) +
          1
        destination_ends[candidate.suffix_end] = destination_ends
          .get(candidate.suffix_end)
          .unwrap_or(0) +
          1
      }
      LiteralLinkDisposition => {
        literal_destination_starts[candidate.suffix_start] = literal_destination_starts
          .get(candidate.suffix_start)
          .unwrap_or(0) +
          1
        literal_destination_ends[candidate.suffix_end] = literal_destination_ends
          .get(candidate.suffix_end)
          .unwrap_or(0) +
          1
      }
    }
    candidate_by_opener[candidate.opener_start] = index
    candidate_by_label_closer[candidate.label_closer_start] = index
  }
  let label_stack : Array[Int32] = []
  let mut destination_coverage = 0
  let mut literal_destination_coverage = 0
  for token in tokens {
    let offset = token.start
    destination_coverage = destination_coverage -
      destination_ends.get(offset).unwrap_or(0)
    destination_coverage = destination_coverage +
      destination_starts.get(offset).unwrap_or(0)
    literal_destination_coverage = literal_destination_coverage -
      literal_destination_ends.get(offset).unwrap_or(0)
    literal_destination_coverage = literal_destination_coverage +
      literal_destination_starts.get(offset).unwrap_or(0)
    match candidate_by_opener.get(offset) {
      Some(index) => label_stack.push(index)
      None => ()
    }
    match inline_autolink_candidate_index_for_opener(autolinks, offset) {
      Some(autolink_index) => {
        let autolink = autolinks.candidates[autolink_index]
        if destination_coverage > 0 ||
          (
            literal_destination_coverage > 0 &&
            !(autolink.kind is InlineHtmlAngle)
          ) {
          autolinks.candidates[autolink_index].active = false
        } else {
          for stack_index = label_stack.length() - 1
              stack_index >= 0
              stack_index = stack_index - 1 {
            let link_index = label_stack[stack_index]
            let link = links.candidates[link_index]
            // All candidates enter `active`; this break only fires for links
            // already deactivated by an earlier autolink in this same pass,
            // so every remaining ancestor is inactive too.
            if !link.active {
              break
            }
            if autolink.kind is InlineHtmlAngle &&
              autolink.end <= link.label_closer_start {
              // Inline HTML may nest in eligible link or image label content.
              break
            }
            if autolink.end <= link.label_closer_start && link.is_image {
              break
            }
            link.active = false
            mark_inline_link_candidate_literal_boundaries(
              links, link, literal_openers,
            )
          }
        }
      }
      None => ()
    }
    match candidate_by_label_closer.get(offset) {
      Some(index) =>
        match label_stack.pop() {
          Some(open_index) if open_index == index => ()
          _ => abort("link label stack lost source nesting")
        }
      None => ()
    }
  }
}

///|
fn analysis_delimiter_marker(
  kind : InlineAnalysisTokenKind,
) -> @delimiter.EmphasisDelimiterMarker? {
  match kind {
    AnalysisAsterisk => Some(@delimiter.AsteriskDelimiter)
    AnalysisUnderscore => Some(@delimiter.UnderscoreDelimiter)
    _ => None
  }
}

///|
fn build_inline_delimiter_plan(
  tokens : Array[InlineAnalysisToken],
  code_delimiters : CodeSpanDelimiterIndex,
  links : InlineLinkDelimiterIndex,
) -> @delimiter.DelimiterResolutionPlan {
  let events : Array[@delimiter.DelimiterResolverEvent] = []
  let mut previous_char : Char? = None
  let mut index = 0
  while index < tokens.length() {
    match inline_autolink_candidate_for_opener(links, tokens[index].start) {
      Some(candidate) => {
        events.push(
          @delimiter.OpaqueInlineEvent(
            @delimiter.DelimiterSourceRange(candidate.start, candidate.end),
          ),
        )
        while index < tokens.length() && tokens[index].end < candidate.end {
          index = index + 1
        }
        guard index < tokens.length() && tokens[index].end == candidate.end else {
          abort("autolink candidate range points outside its inline container")
        }
        previous_char = Some('>')
        index = index + 1
        continue
      }
      None => ()
    }
    match analysis_code_closer_index(tokens, index, code_delimiters) {
      Some(closer) => {
        events.push(
          @delimiter.OpaqueInlineEvent(
            @delimiter.DelimiterSourceRange(
              tokens[index].start,
              tokens[closer].end,
            ),
          ),
        )
        previous_char = Some('`')
        index = closer + 1
      }
      None =>
        match inline_link_candidate_for_suffix(links, tokens[index].start) {
          Some(candidate) => {
            let suffix_end = candidate.suffix_end
            let start = tokens[index].start
            while index < tokens.length() && tokens[index].end < suffix_end {
              index = index + 1
            }
            guard index < tokens.length() && tokens[index].end == suffix_end else {
              abort("link candidate range points outside its inline container")
            }
            events.push(
              @delimiter.OpaqueInlineEvent(
                @delimiter.DelimiterSourceRange(start, suffix_end),
              ),
            )
            previous_char = match candidate.form {
              InlineTargetForm => Some(')')
              FullReferenceForm | CollapsedReferenceForm => Some(']')
            }
            index = index + 1
          }
          None => {
            if inline_link_candidate_for_opener(links, tokens[index].start)
              is Some(_) {
              events.push(@delimiter.PushLinkLabelScope)
            }
            match analysis_delimiter_marker(tokens[index].kind) {
              Some(marker) => {
                let start = tokens[index].start
                let mut end = tokens[index].end
                let mut next = index + 1
                while next < tokens.length() &&
                      analysis_delimiter_marker(tokens[next].kind) ==
                      Some(marker) &&
                      tokens[next].start == end {
                  end = tokens[next].end
                  next = next + 1
                }
                let after = if next < tokens.length() {
                  tokens[next].first
                } else {
                  None
                }
                events.push(
                  @delimiter.DelimiterRunEvent(
                    @delimiter.delimiter_run_fact(
                      marker,
                      start,
                      end - start,
                      delimiter_neighbor_from_char(previous_char),
                      delimiter_neighbor_from_char(after),
                      escaped=false,
                    ),
                  ),
                )
                previous_char = if marker is @delimiter.AsteriskDelimiter {
                  Some('*')
                } else {
                  Some('_')
                }
                index = next
              }
              None => {
                previous_char = tokens[index].last
                if inline_link_candidate_for_label_closer(
                    links,
                    tokens[index].start,
                  )
                  is Some(_) {
                  events.push(@delimiter.ResolveLinkLabelScope)
                }
                index = index + 1
              }
            }
          }
        }
    }
  }
  @delimiter.resolve_delimiter_events(events)
}

///|
fn delimiter_event_range(
  event : @delimiter.DelimiterPlanEvent,
) -> @delimiter.DelimiterSourceRange {
  match event {
    OpenEmphasisDelimiter(_, range)
    | CloseEmphasisDelimiter(_, range)
    | LiteralEmphasisDelimiter(_, range) => range
  }
}

///|
fn delimiter_token_matches_marker(
  token : @token.Token,
  marker : @delimiter.EmphasisDelimiterMarker,
) -> Bool {
  match (token, marker) {
    (Star, @delimiter.AsteriskDelimiter)
    | (Underscore, @delimiter.UnderscoreDelimiter) => true
    _ => false
  }
}

///|
fn emit_planned_delimiter_range(
  ctx : Ctx,
  range : @delimiter.DelimiterSourceRange,
  kind : @syntax.SyntaxKind,
  marker : @delimiter.EmphasisDelimiterMarker?,
) -> Unit {
  let @delimiter.DelimiterSourceRange(start, end) = range
  let mut offset = start
  let mut inferred_marker : @delimiter.EmphasisDelimiterMarker? = marker
  while offset < end {
    let current = ctx.current_range()
    guard current.start.value == offset &&
      current.end.value - current.start.value == 1 else {
      abort("delimiter plan range must align with one-character lexer facts")
    }
    let current_marker = match ctx.peek() {
      Star => @delimiter.AsteriskDelimiter
      Underscore => @delimiter.UnderscoreDelimiter
      _ => abort("delimiter plan range must point at a delimiter token")
    }
    match inferred_marker {
      Some(expected) => {
        guard delimiter_token_matches_marker(ctx.peek(), expected) else {
          abort("delimiter plan marker does not match the lexer token")
        }
      }
      None => inferred_marker = Some(current_marker)
    }
    ctx.bump(kind~)
    offset = current.end.value
  }
  guard offset == end else {
    abort("delimiter plan range must end on a lexer token boundary")
  }
}

///|
fn advance_delimiter_cursor_past(
  cursor : InlineDelimiterPlanCursor,
  pos : Int32,
) -> Unit {
  while cursor.event_index < cursor.events.length() {
    let @delimiter.DelimiterSourceRange(_, end) = delimiter_event_range(
      cursor.events[cursor.event_index],
    )
    if end <= pos {
      cursor.event_index = cursor.event_index + 1
    } else {
      break
    }
  }
}

///|
fn try_emit_planned_delimiter(
  ctx : Ctx,
  delimiters : CodeSpanDelimiterIndex,
  links : InlineLinkDelimiterIndex,
  cursor : InlineDelimiterPlanCursor,
  continue_line : () -> Bool,
) -> Bool {
  guard cursor.event_index < cursor.events.length() else { return false }
  let event = cursor.events[cursor.event_index]
  let @delimiter.DelimiterSourceRange(start, _) = delimiter_event_range(event)
  guard delimiter_event_is_ready(
    current_start=ctx.current_range().start.value,
    event_start=start,
  ) else {
    return false
  }
  match event {
    OpenEmphasisDelimiter(kind, range) => {
      let node_kind = match kind {
        @delimiter.ResolvedEmphasis => @syntax.ItalicNode
        @delimiter.ResolvedStrong => @syntax.BoldNode
      }
      let end = cursor.decisions.emphasis_ends
        .get(start)
        .unwrap_or_else(() => {
          abort("delimiter plan emitted an unbalanced emphasis open")
        })
      if at_nesting_limit(ctx) {
        emit_span_as_text(ctx, end, cursor, continue_line)
        return true
      }
      ignore(
        ctx.node(node_kind, key=cursor.decisions.reuse_key(start, end), () => {
          emit_planned_delimiter_range(
            ctx,
            range,
            @syntax.EmphasisDelimiterToken,
            None,
          )
          cursor.event_index = cursor.event_index + 1
          cursor.emphasis_depth = cursor.emphasis_depth + 1
          while true {
            if cursor.event_index < cursor.events.length() {
              match cursor.events[cursor.event_index] {
                CloseEmphasisDelimiter(close_kind, close_range) => {
                  let @delimiter.DelimiterSourceRange(close_start, _) = close_range
                  if close_start == ctx.current_range().start.value {
                    guard close_kind == kind else {
                      abort(
                        "delimiter plan emitted an unbalanced emphasis close",
                      )
                    }
                    emit_planned_delimiter_range(
                      ctx,
                      close_range,
                      @syntax.EmphasisDelimiterToken,
                      None,
                    )
                    cursor.event_index = cursor.event_index + 1
                    cursor.emphasis_depth = cursor.emphasis_depth - 1
                    break
                  }
                }
                _ => ()
              }
            }
            if at_line_break(ctx) {
              guard continue_line() else {
                abort("inline container ended with unclosed emphasis nodes")
              }
              continue
            }
            guard !token_is_inline_end(ctx.peek()) else {
              abort("inline container ended with unclosed emphasis nodes")
            }
            match ctx.peek() {
              Backtick =>
                parse_indexed_inline_code(ctx, delimiters, continue_line)
              _ => parse_inline(ctx, delimiters, links, cursor, continue_line)
            }
          }
        }),
      )
      advance_delimiter_cursor_past(cursor, ctx.current_range().start.value)
    }
    CloseEmphasisDelimiter(_, _) =>
      abort("delimiter plan emitted an unbalanced emphasis close")
    LiteralEmphasisDelimiter(marker, range) => {
      emit_planned_delimiter_range(ctx, range, @syntax.TextToken, Some(marker))
      cursor.event_index = cursor.event_index + 1
    }
  }
  true
}

///|
fn delimiter_event_is_ready(
  current_start~ : Int32,
  event_start~ : Int32,
) -> Bool {
  guard event_start >= current_start else {
    abort("delimiter plan event was skipped by parser emission")
  }
  event_start == current_start
}

///|
fn validate_delimiter_cursor_completion(
  event_index~ : Int32,
  event_count~ : Int32,
  emphasis_depth~ : Int32,
) -> Unit {
  guard event_index == event_count else {
    abort("inline container ended with unconsumed delimiter plan events")
  }
  guard emphasis_depth == 0 else {
    abort("inline container ended with unclosed emphasis nodes")
  }
}

///|
fn index_code_span_delimiter_run(
  index : CodeSpanDelimiterIndex,
  previous_by_length : Map[Int32, Int32],
  start : Int32,
  run_length : Int32,
  eligible_opener : Bool,
) -> Unit {
  index.eligible_openers[start] = eligible_opener
  match previous_by_length.get(run_length) {
    Some(previous) => index.successors[previous] = start
    None => ()
  }
  previous_by_length[run_length] = start
}

///|
fn build_code_span_delimiter_index(
  tokens : Array[InlineAnalysisToken],
) -> CodeSpanDelimiterIndex {
  let index : CodeSpanDelimiterIndex = {
    eligible_openers: Map([]),
    successors: Map([]),
    has_angle_open: false,
  }
  let previous_by_length : Map[Int32, Int32] = Map([])
  let mut preceding_text_ends_escaped = false
  for token in tokens {
    if token.kind == AnalysisAngleOpen {
      index.has_angle_open = true
    }
    if token.kind == AnalysisBacktick {
      index_code_span_delimiter_run(
        index,
        previous_by_length,
        token.start,
        token.end - token.start,
        !preceding_text_ends_escaped,
      )
      preceding_text_ends_escaped = false
    } else {
      preceding_text_ends_escaped = token.ends_with_odd_backslashes
    }
  }
  index
}

///|
/// What the analysis decided about each delimiter, summed up so that any range
/// can be compared with an earlier parse. How a link or emphasis reads depends
/// on the text around it, but only through the decisions inside its own range.
priv struct InlineDecisionIndex {
  tokens : Array[InlineAnalysisToken]
  /// Polynomial hash of the decisions in front of each token.
  prefix_hashes : Array[Int32]
  powers : Array[Int32]
  /// End of each emphasis node by its start.
  emphasis_ends : Map[Int32, Int32]
}

///|
/// The decision the parser reads at a token, or 0 for plain text.
fn inline_link_decision(
  token : InlineAnalysisToken,
  delimiters : CodeSpanDelimiterIndex,
  links : InlineLinkDelimiterIndex,
) -> Int32 {
  let start = token.start
  match token.kind {
    AnalysisLeftBracket =>
      if inline_link_candidate_for_opener(links, start) is Some(link) {
        let form = match link.form {
          InlineTargetForm => 0
          FullReferenceForm => 1
          CollapsedReferenceForm => 2
        }
        let is_literal = link.disposition is LiteralLinkDisposition
        let label_length = link.label_closer_start - start
        (1, form, is_literal, label_length, link.suffix_end - start).hash()
      } else if links.reference_openers.contains(start) {
        2
      } else {
        0
      }
    AnalysisRightBracket if links.code_conflict_closers.contains(start) => 3
    AnalysisLeftParen | AnalysisRightParen if links.code_conflict_parens.contains(
        start,
      ) => 4
    AnalysisAngleOpen =>
      inline_autolink_candidate_for_opener(links, start).map_or(0, angle => {
        (5, angle.end - start).hash()
      })
    AnalysisBacktick if delimiters.eligible_openers.get_or_default(start, false) &&
      delimiters.successors.get(start) is Some(closer) =>
      (6, closer - start).hash()
    _ => 0
  }
}

///|
fn InlineDecisionIndex::InlineDecisionIndex(
  tokens : Array[InlineAnalysisToken],
  delimiters : CodeSpanDelimiterIndex,
  links : InlineLinkDelimiterIndex,
  events : ReadOnlyArray[@delimiter.DelimiterPlanEvent],
) -> InlineDecisionIndex {
  let prefix_hashes = [0]
  let powers = [1]
  let emphasis_ends : Map[Int32, Int32] = Map([])
  let open_emphasis : Array[Int32] = []
  let mut event_index = 0
  let mut hash = 0
  let mut power = 1
  for token in tokens {
    let mut decision = inline_link_decision(token, delimiters, links)
    if event_index < events.length() {
      let event = events[event_index]
      let @delimiter.DelimiterSourceRange(start, end) = delimiter_event_range(
        event,
      )
      if start == token.start {
        event_index += 1
        let tag = match event {
          OpenEmphasisDelimiter(_, _) => {
            open_emphasis.push(start)
            7
          }
          CloseEmphasisDelimiter(_, _) => {
            if open_emphasis.pop() is Some(open_start) {
              emphasis_ends[open_start] = end
            }
            8
          }
          LiteralEmphasisDelimiter(_, _) => 9
        }
        decision = (tag, end - start).hash()
      }
    }
    hash = hash * 1000003 + decision
    power *= 1000003
    prefix_hashes.push(hash)
    powers.push(power)
  }
  { tokens, prefix_hashes, powers, emphasis_ends, }
}

///|
fn InlineDecisionIndex::reuse_key(
  self : InlineDecisionIndex,
  start : Int32,
  end : Int32,
) -> NodeKey {
  let index_at = (offset : Int32) => {
    match
      self.tokens[:].binary_search_by(token => token.start.compare(offset)) {
      Ok(index) | Err(index) => index
    }
  }
  let first = index_at(start)
  let last = index_at(end)
  let decisions = self.prefix_hashes[last] -
    self.prefix_hashes[first] * self.powers[last - first]
  InlineDecisions(len=end - start, hash=decisions)
}

///|
fn parse_indexed_inline_container_with_decision(
  ctx : Ctx,
  decide : (Bool) -> TextLineDecision,
) -> TextLineDecision {
  if try_parse_plain_inline_container(ctx, () => decide(true)) is Some(stop) {
    return stop
  }
  let continue_line = () => {
    match decide(false) {
      Continue(line) => {
        line.apply(ctx)
        true
      }
      SetextUnderline | Stop => false
    }
  }
  let analysis_tokens = ctx.lookahead(() => {
    collect_inline_analysis_tokens(ctx, continue_line)
  })
  let delimiters = build_code_span_delimiter_index(analysis_tokens)
  let links = index_inline_links(analysis_tokens, delimiters)
  let delimiter_plan = build_inline_delimiter_plan(
    analysis_tokens, delimiters, links,
  )
  let delimiter_cursor : InlineDelimiterPlanCursor = {
    events: delimiter_plan.events,
    event_index: 0,
    emphasis_depth: 0,
    decisions: InlineDecisionIndex(
      analysis_tokens,
      delimiters,
      links,
      delimiter_plan.events,
    ),
  }
  let mut stop_reason = Stop
  while true {
    while !token_is_inline_end(ctx.peek()) {
      match ctx.peek() {
        Backtick => parse_indexed_inline_code(ctx, delimiters, continue_line)
        _ =>
          parse_inline(ctx, delimiters, links, delimiter_cursor, continue_line)
      }
    }
    guard at_line_break(ctx) else { break }
    match decide(true) {
      Continue(line) => line.apply(ctx)
      stop => {
        stop_reason = stop
        break
      }
    }
  }
  validate_delimiter_cursor_completion(
    event_index=delimiter_cursor.event_index,
    event_count=delimiter_cursor.events.length(),
    emphasis_depth=delimiter_cursor.emphasis_depth,
  )
  stop_reason
}

///|
fn parse_indexed_inline_container(
  ctx : Ctx,
  decide : () -> LineContinuation?,
) -> Unit {
  ignore(
    parse_indexed_inline_container_with_decision(ctx, _ => {
      match decide() {
        Some(line) => Continue(line)
        None => Stop
      }
    }),
  )
}

///|
fn parse_indexed_inline_container_without_continuation(ctx : Ctx) -> Unit {
  ignore(parse_indexed_inline_container_with_decision(ctx, _ => Stop))
}

///|
/// Emit the span that ends at source offset `end`. The analysis pass already
/// proved the span reachable inside this container, so its extent is the only
/// authority here: no token rule may end the span early.
fn emit_indexed_span(
  ctx : Ctx,
  end : Int32,
  continue_line : () -> Bool,
  emit : () -> Unit,
) -> Unit {
  while ctx.current_range().start.value < end {
    if at_line_break(ctx) {
      guard continue_line() else {
        abort("indexed inline span crossed its container boundary")
      }
    } else {
      emit()
    }
  }
  guard ctx.current_range().start.value == end else {
    abort("indexed inline span did not end on a lexer token boundary")
  }
}

///|
/// Emit an emphasis or link that may not nest any deeper as text, along with
/// everything inside it.
fn emit_span_as_text(
  ctx : Ctx,
  end : Int32,
  cursor : InlineDelimiterPlanCursor,
  continue_line : () -> Bool,
) -> Unit {
  emit_indexed_span(ctx, end, continue_line, () => {
    ctx.bump(kind=@syntax.TextToken)
  })
  advance_delimiter_cursor_past(cursor, end)
}

///|
fn bump_span_punctuation(ctx : Ctx) -> Unit {
  ctx.bump(
    kind=match ctx.peek() {
      Star => @syntax.StarToken
      Backtick => @syntax.BacktickToken
      LeftBracket => @syntax.LeftBracketToken
      RightBracket => @syntax.RightBracketToken
      LeftParen => @syntax.LeftParenToken
      RightParen => @syntax.RightParenToken
      _ => @syntax.TextToken
    },
  )
}

///|
fn parse_indexed_inline_code(
  ctx : Ctx,
  delimiters : CodeSpanDelimiterIndex,
  continue_line : () -> Bool,
) -> Unit {
  let opener_start = ctx.current_range().start.value
  guard delimiters.eligible_openers.get_or_default(opener_start, false) &&
    delimiters.successors.get(opener_start) is Some(closer_start) else {
    ctx.bump()
    return
  }
  let _ = ctx.node(@syntax.InlineCodeNode, () => {
    ctx.bump()
    emit_indexed_span(ctx, closer_start, continue_line, () => {
      bump_span_punctuation(ctx)
    })
    ctx.bump()
  })
}

///|
fn parse_indexed_inline_autolink(
  ctx : Ctx,
  candidate : InlineAutolinkCandidate,
  continue_line : () -> Bool,
) -> Unit {
  guard ctx.current_range().start.value == candidate.start else {
    abort("indexed autolink did not reach its opening angle")
  }
  let kind = match candidate.kind {
    @inline_angle.InlineAngleKind::Uri => @syntax.UriAutolinkNode
    @inline_angle.InlineAngleKind::Email => @syntax.EmailAutolinkNode
    @inline_angle.InlineAngleKind::InlineHtmlAngle => @syntax.InlineHtmlNode
  }
  let _ = ctx.node(kind, () => {
    emit_indexed_span(ctx, candidate.end, continue_line, () => {
      match ctx.peek() {
        OrderedListMarker(_) => ctx.bump(kind=@syntax.TextToken)
        _ => ctx.bump()
      }
    })
  })
}

///|
fn parse_indexed_inline_angles_in_literal_line(ctx : Ctx) -> Unit {
  let analysis_tokens = ctx.lookahead(() => {
    collect_inline_analysis_tokens(ctx, () => false)
  })
  let delimiters = build_code_span_delimiter_index(analysis_tokens)
  let angles = if delimiters.has_angle_open {
    Some(index_inline_autolinks(analysis_tokens, delimiters))
  } else {
    None
  }
  while !token_is_inline_end(ctx.peek()) {
    let candidate = match angles {
      Some(angles) =>
        inline_autolink_candidate_at(angles, ctx.current_range().start.value)
      None => None
    }
    match candidate {
      Some(candidate) =>
        parse_indexed_inline_autolink(ctx, candidate, () => false)
      None => ctx.bump(kind=@syntax.TextToken)
    }
  }
}

///|
/// Parse a single inline element.
fn parse_inline(
  ctx : Ctx,
  delimiters : CodeSpanDelimiterIndex,
  links : InlineLinkDelimiterIndex,
  delimiter_cursor : InlineDelimiterPlanCursor,
  continue_line : () -> Bool,
) -> Unit {
  if try_emit_planned_delimiter(
      ctx, delimiters, links, delimiter_cursor, continue_line,
    ) {
    return
  }
  match
    inline_autolink_candidate_for_opener(links, ctx.current_range().start.value) {
    Some(candidate) => {
      parse_indexed_inline_autolink(ctx, candidate, continue_line)
      return
    }
    None => ()
  }
  match ctx.peek() {
    Star | Underscore => ctx.bump(kind=@syntax.TextToken)
    Backtick => parse_indexed_inline_code(ctx, delimiters, continue_line)
    LeftParen | RightParen if links.code_conflict_parens.contains(
        ctx.current_range().start.value,
      ) => ctx.bump(kind=@syntax.TextToken)
    RightBracket if links.code_conflict_closers.contains(
        ctx.current_range().start.value,
      ) => ctx.bump(kind=@syntax.TextToken)
    LeftBracket => {
      let opener_start = ctx.current_range().start.value
      if inline_link_candidate_for_opener(links, opener_start) is Some(_) {
        parse_link(ctx, delimiters, links, delimiter_cursor, continue_line)
      } else if links.reference_openers.contains(opener_start) {
        let _ = ctx.node(@syntax.ReferenceLinkOpenerNode, () => ctx.bump())
      } else {
        ctx.bump(kind=@syntax.TextToken)
      }
    }
    // The lexer can still be in raw-block mode after an opener that the parser
    // read as indented code; the lines that follow are ordinary text.
    Text(_) | Indentation(_) | CodeText(_) | HtmlText(_) =>
      ctx.bump(kind=@syntax.TextToken)
    OrderedListMarker(_) => ctx.bump(kind=@syntax.TextToken)
    _ =>
      // Unexpected inline token — emit as error
      ctx.bump_as_error()
  }
}

///|
/// Parse link: [text](url)
fn parse_link(
  ctx : Ctx,
  delimiters : CodeSpanDelimiterIndex,
  links : InlineLinkDelimiterIndex,
  delimiter_cursor : InlineDelimiterPlanCursor,
  continue_line : () -> Bool,
) -> Unit {
  let opener_start = ctx.current_range().start.value
  guard inline_link_candidate_for_opener(links, opener_start) is Some(candidate) else {
    abort("parse_link requires a pre-indexed confirmed link")
  }
  if at_nesting_limit(ctx) {
    emit_span_as_text(
      ctx,
      candidate.suffix_end,
      delimiter_cursor,
      continue_line,
    )
    return
  }
  ignore(
    ctx.node(
      @syntax.LinkNode,
      key=delimiter_cursor.decisions.reuse_key(
        opener_start,
        candidate.suffix_end,
      ),
      () => {
        ctx.bump()
        // The link index owns bracket matching. Earlier unmatched brackets are
        // literal label text and must not terminate a confirmed outer label.
        emit_indexed_span(ctx, candidate.label_closer_start, continue_line, () => {
          match ctx.peek() {
            RightBracket => ctx.bump(kind=@syntax.TextToken)
            LeftBracket if inline_link_candidate_for_opener(
                links,
                ctx.current_range().start.value,
              )
              is None => ctx.bump(kind=@syntax.TextToken)
            _ =>
              parse_inline(
                ctx, delimiters, links, delimiter_cursor, continue_line,
              )
          }
        })
        ctx.bump()
        let closer_start = candidate.suffix_end - 1
        match (candidate.disposition, candidate.form) {
          (ValidLinkDisposition, InlineTargetForm) => {
            ctx.bump()
            emit_indexed_span(ctx, closer_start, continue_line, () => {
              if ctx.peek() is Star {
                ctx.bump(kind=@syntax.TextToken)
              } else {
                bump_span_punctuation(ctx)
              }
            })
            ctx.bump()
          }
          (ValidLinkDisposition, _) => {
            ctx.bump()
            emit_indexed_span(ctx, closer_start, continue_line, () => {
              if ctx.peek() is (Star | LeftParen | RightParen) {
                ctx.bump(kind=@syntax.TextToken)
              } else {
                bump_span_punctuation(ctx)
              }
            })
            ctx.bump()
          }
          // A malformed-but-bounded candidate stays in one LinkNode envelope with
          // its suffix typed as text; only its inline HTML keeps a node, which
          // lowering preserves without recovery nodes.
          (LiteralLinkDisposition, form) =>
            emit_indexed_span(ctx, candidate.suffix_end, continue_line, () => {
              match
                inline_autolink_candidate_for_opener(
                  links,
                  ctx.current_range().start.value,
                ) {
                Some({ kind: InlineHtmlAngle, .. } as angle) if form
                  is InlineTargetForm &&
                  angle.end <= candidate.suffix_end =>
                  parse_indexed_inline_autolink(ctx, angle, continue_line)
                _ => ctx.bump(kind=@syntax.TextToken)
              }
            })
        }
      },
    ),
  )
  advance_delimiter_cursor_past(
    delimiter_cursor,
    ctx.current_range().start.value,
  )
}

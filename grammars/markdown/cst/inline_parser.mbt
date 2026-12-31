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
/// A backslash escapes the first backtick of a run, but not inside code. So a
/// run always closes a code span as a whole, and opens one without the escaped
/// backtick.
priv struct CodeSpanDelimiterIndex {
  /// Start and end of the run that closes the code span opened at an offset.
  closers : Map[Int32, (Int32, Int32)]
  has_angle_open : Bool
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
  AnalysisEscapedBacktick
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
}

///|
priv struct InlineLinkDelimiterIndex {
  links : Array[InlineLink]
  autolinks : InlineAutolinkIndex?
  link_by_opener : Map[Int32, Int32]
  link_by_suffix : Map[Int32, Int32]
  link_by_label_closer : Map[Int32, Int32]
  /// The `]` and `(` of link targets that the text ends in.
  unfinished : Set[Int32]
}

///|
priv enum InlineLinkForm {
  InlineTargetForm
  FullReferenceForm
  CollapsedReferenceForm
  ShortcutReferenceForm
}

///|
/// A bracket pair that is a link or an image for certain. A shortcut has no
/// suffix: it starts and ends where the label ends.
priv struct InlineLink {
  opener_start : Int32
  label_closer_start : Int32
  suffix_start : Int32
  suffix_end : Int32
  form : InlineLinkForm
}

///|
priv struct InlineAutolinkCandidate {
  kind : @inline_angle.InlineAngleKind
  start : Int32
  end : Int32
}

///|
priv struct InlineAutolinkIndex {
  // Source-ordered, for binary search.
  candidates : Array[InlineAutolinkCandidate]
}

///|
fn bracket_opens_image(
  tokens : Array[InlineAnalysisToken],
  opener_index : Int32,
) -> Bool {
  guard opener_index > 0 else { return false }
  let previous = tokens[opener_index - 1]
  previous.end == tokens[opener_index].start &&
  previous.last == Some('!') &&
  previous.text.has_suffix("!") &&
  !@line_metrics.text_ends_with_odd_backslashes(
    previous.text[:previous.text.length() - 1],
  )
}

///|
fn InlineLinkDelimiterIndex::at_opener(
  self : InlineLinkDelimiterIndex,
  offset : Int32,
) -> InlineLink? {
  self.link_by_opener.get(offset).map(index => self.links[index])
}

///|
fn InlineLinkDelimiterIndex::at_label_closer(
  self : InlineLinkDelimiterIndex,
  offset : Int32,
) -> InlineLink? {
  self.link_by_label_closer.get(offset).map(index => self.links[index])
}

///|
fn InlineLinkDelimiterIndex::at_suffix(
  self : InlineLinkDelimiterIndex,
  offset : Int32,
) -> InlineLink? {
  self.link_by_suffix.get(offset).map(index => self.links[index])
}

///|
fn inline_autolink_candidate_at(
  autolinks : InlineAutolinkIndex,
  opener_start : Int32,
) -> InlineAutolinkCandidate? {
  match
    autolinks.candidates[:].binary_search_by(candidate => {
      candidate.start.compare(opener_start)
    }) {
    Ok(index) => Some(autolinks.candidates[index])
    Err(_) => None
  }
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
    EscapedDelimiter('`') => AnalysisEscapedBacktick
    EscapedDelimiter('>') => AnalysisAngleClose
    _ => AnalysisOther
  }
}

///|
/// True only when a token can be committed directly as text without
/// running inline delimiter/link indexing. `LeftBracket` is included because
/// it can only become a link or reference opener if a later `RightBracket`
/// appears, which forces backtracking to the indexed pass.
fn inline_token_is_plain_text(ctx : Ctx, token : @token.Token) -> Bool {
  match token {
    LeftBracket | Indentation(_) | EscapedDelimiter(_) => true
    OrderedListMarker(_) => true
    Text(_) => {
      let text = ctx.current_text()
      text != "<" && text != ">"
    }
    _ => false
  }
}

///|
/// Commit the current token as text. An escaped delimiter keeps its kind, which
/// says that the backslash in front of it is not text.
fn bump_as_text(ctx : Ctx) -> Unit {
  ctx.bump(
    kind=match ctx.peek() {
      EscapedDelimiter(_) => @syntax.EscapedDelimiterToken
      _ => @syntax.TextToken
    },
  )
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
        // Inline content cannot define a label, so its structure can wait.
        if !ctx.collecting_definitions() &&
          !inline_token_is_plain_text(ctx, token) {
          raise @loom.Backtrack
        }
        bump_as_text(ctx)
      }
      if at_line_break(ctx) {
        match decide() {
          Continue(line) => ignore(line.apply(ctx))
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
/// `next_line` moves into the next line of the container, if there is one, and
/// returns the offset where the line's own text begins, behind quote markers and
/// indentation.
fn collect_inline_analysis_tokens(
  ctx : Ctx,
  next_line : () -> Int32?,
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
      })
      ctx.bump(kind=@syntax.TextToken)
    }
    if at_line_break(ctx) {
      let boundary_text = ctx.current_text()
      let boundary_start = ctx.current_range().start.value
      if next_line() is Some(text_start) {
        let next_start = ctx.current_range().start.value
        let line_break_end = boundary_start + boundary_text.length()
        // A line can start with text that would open a block elsewhere, such as
        // `2.`. What stands in front of it is not text.
        let text : StringView = if line_break_end == text_start {
          boundary_text.data().unsafe_view(start=boundary_start, end=next_start)
        } else {
          boundary_text.to_owned() +
          boundary_text
          .data()
          .unsafe_view(start=text_start, end=next_start)
          .to_owned()
        }
        tokens.push({
          kind: AnalysisLineBoundary,
          text,
          start: boundary_start,
          end: next_start,
          first: Some('\n'),
          last: last_char_in_inline_text(text),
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
/// The analyzed text as one string, in which links and inline HTML are read
/// raw, with offsets that map back to tokens.
priv struct InlineRawText {
  text : String
  tokens : Array[InlineAnalysisToken]
  /// Start of each token in `text`, unless that is the source itself.
  starts : Array[Int32]?
}

///|
fn InlineRawText::InlineRawText(
  tokens : Array[InlineAnalysisToken],
) -> InlineRawText {
  if contiguous_inline_analysis_source(tokens) is Some((view, _)) {
    return { text: view.data(), tokens, starts: None, }
  }
  let buffer = StringBuilder()
  let starts = []
  let mut length = 0
  for token in tokens {
    starts.push(length)
    buffer.write_stringview(token.text)
    length += token.text.length()
  }
  { text: buffer.to_string(), tokens, starts: Some(starts), }
}

///|
fn InlineRawText::start_of(self : InlineRawText, index : Int32) -> Int32 {
  match self.starts {
    Some(starts) => starts[index]
    None => self.tokens[index].start
  }
}

///|
/// The part of `text` that belongs to the container, and where it starts.
fn InlineRawText::container_view(self : InlineRawText) -> (StringView, Int32) {
  match self.starts {
    Some(_) => (self.text[:], 0)
    None => {
      let start = self.tokens[0].start
      let end = self.tokens[self.tokens.length() - 1].end
      (self.text.unsafe_view(start~, end~), start)
    }
  }
}

///|
/// The token of the given kind that starts at `offset` in `text`.
fn InlineRawText::token_at(
  self : InlineRawText,
  offset : Int32,
  kind : InlineAnalysisTokenKind,
) -> Int32? {
  let found = match self.starts {
    Some(starts) => starts[:].binary_search(offset)
    None =>
      self.tokens[:].binary_search_by(token => token.start.compare(offset))
  }
  match found {
    Ok(index) if self.tokens[index].kind == kind => Some(index)
    _ => None
  }
}

///|
priv struct InlineBracket {
  index : Int32
  is_image : Bool
  /// Whether another bracket opened behind this one, so that the text up to
  /// its closer is no reference label.
  mut holds_bracket : Bool
}

///|
/// The link that the bracket pair forms, if it is one, and the index of its
/// last token.
fn resolve_bracket_pair(
  raw : InlineRawText,
  opener : InlineBracket,
  closer : Int32,
  is_defined : (String) -> Bool,
) -> (InlineLink, Int32)? {
  let tokens = raw.tokens
  let link = (form : InlineLinkForm, last : Int32) => {
    let link = InlineLink::{
      opener_start: tokens[opener.index].start,
      label_closer_start: tokens[closer].start,
      suffix_start: tokens[closer].end,
      suffix_end: tokens[last].end,
      form,
    }
    (link, last)
  }
  let is_reference = (start : Int32, end : Int32) => {
    @link_syntax.reference_label(raw.text.unsafe_view(start~, end~).to_owned())
    is Some(label) &&
    is_defined(label)
  }
  let next = tokens.get(closer + 1).map(token => token.kind)
  if next == Some(AnalysisLeftParen) &&
    @link_syntax.scan_inline_link_target(raw.text, raw.start_of(closer + 1))
    is Some(target) &&
    raw.token_at(target.closer, AnalysisRightParen) is Some(last) {
    return Some(link(InlineTargetForm, last))
  }
  let form_and_last = if next == Some(AnalysisLeftBracket) {
    let start = raw.start_of(closer + 1)
    match
      @link_syntax.scan_reference_label(raw.text, start).bind(end => {
        raw.token_at(end, AnalysisRightBracket)
      }) {
      Some(last) if last > closer + 2 =>
        return if is_reference(start + 1, raw.start_of(last)) {
          Some(link(FullReferenceForm, last))
        } else {
          None
        }
      Some(last) => (CollapsedReferenceForm, last)
      None => (ShortcutReferenceForm, closer)
    }
  } else {
    (ShortcutReferenceForm, closer)
  }
  let (form, last) : (InlineLinkForm, Int32) = form_and_last
  guard !opener.holds_bracket &&
    is_reference(raw.start_of(opener.index) + 1, raw.start_of(closer)) else {
    return None
  }
  Some(link(form, last))
}

///|
/// Decide every code span, autolink, inline HTML and link in one pass from left
/// to right. Whatever starts first wins, and a link is decided at its `]`,
/// where all brackets inside it are settled; so spans nest and never cross.
fn index_inline_links(
  tokens : Array[InlineAnalysisToken],
  code_delimiters : CodeSpanDelimiterIndex,
  is_defined~ : (String) -> Bool = _ => false,
) -> InlineLinkDelimiterIndex {
  let autolinks : Array[InlineAutolinkCandidate] = []
  let result : InlineLinkDelimiterIndex = {
    links: [],
    autolinks: if code_delimiters.has_angle_open {
      Some({ candidates: autolinks, })
    } else {
      None
    },
    link_by_opener: Map([]),
    link_by_suffix: Map([]),
    link_by_label_closer: Map([]),
    unfinished: Set([]),
  }
  let raw = @lazy.Lazy(() => InlineRawText(tokens))
  let angle_delimiters = @lazy.Lazy(() => {
    @inline_angle.build_inline_angle_delimiter_index(
      raw.force().container_view().0,
    )
  })
  let brackets : Array[InlineBracket] = []
  // Links do not nest, so once a link closes, the `[` around it open none.
  // Those are the first `spent` brackets; an `![` among them stays usable.
  let mut spent = 0
  // `](` that started no link, with no `)` behind it yet.
  let open_targets : Array[Int32] = []
  let mut index = 0
  while index < tokens.length() {
    if analysis_code_closer_index(tokens, index, code_delimiters)
      is Some(closer) {
      index = closer + 1
      continue
    }
    let token = tokens[index]
    match token.kind {
      AnalysisAngleOpen => {
        let raw = raw.force()
        let (view, base) = raw.container_view()
        if @inline_angle.classify_inline_angle_at(
            view,
            raw.start_of(index) - base,
            delimiter_index=angle_delimiters.force(),
          )
          is Some({ kind, end, }) &&
          raw.token_at(base + end - 1, AnalysisAngleClose) is Some(last) {
          autolinks.push({ kind, start: token.start, end: tokens[last].end, })
          if !(kind is InlineHtmlAngle) {
            spent = brackets.length()
          }
          index = last
        }
      }
      AnalysisLeftBracket => {
        if brackets.last() is Some(outer) {
          outer.holds_bracket = true
        }
        brackets.push({
          index,
          is_image: bracket_opens_image(tokens, index),
          holds_bracket: false,
        })
      }
      AnalysisRightBracket =>
        match brackets.pop() {
          Some(opener) => {
            let usable = opener.is_image || brackets.length() >= spent
            spent = spent.min(brackets.length())
            if usable &&
              resolve_bracket_pair(raw.force(), opener, index, is_defined)
              is Some((link, last)) {
              let id = result.links.length()
              result.links.push(link)
              result.link_by_opener[link.opener_start] = id
              result.link_by_label_closer[link.label_closer_start] = id
              if last > index {
                result.link_by_suffix[link.suffix_start] = id
              }
              if !opener.is_image {
                spent = brackets.length()
              }
              index = last
            } else if tokens.get(index + 1) is Some(next) &&
              next.kind == AnalysisLeftParen {
              open_targets.push(index)
            }
          }
          None => ()
        }
      AnalysisRightParen => open_targets.clear()
      _ => ()
    }
    index += 1
  }
  for closer in open_targets {
    result.unfinished.insert(tokens[closer].start)
    result.unfinished.insert(tokens[closer + 1].start)
  }
  result
}

///|
/// The last token of the code span that the token at `index` opens, if any.
fn analysis_code_closer_index(
  tokens : Array[InlineAnalysisToken],
  index : Int32,
  code_delimiters : CodeSpanDelimiterIndex,
) -> Int32? {
  let token = tokens[index]
  guard token.kind == AnalysisBacktick &&
    code_delimiters.closers.get(token.start) is Some((_, closer_end)) else {
    return None
  }
  for i = index + 1; i < tokens.length(); i = i + 1 {
    if tokens[i].end == closer_end {
      return Some(i)
    }
  }
  abort("code delimiter index points outside its inline container")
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
        match links.at_suffix(tokens[index].start) {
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
              _ => Some(']')
            }
            index = index + 1
          }
          None => {
            if links.at_opener(tokens[index].start) is Some(_) {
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
                if links.at_label_closer(tokens[index].start) is Some(_) {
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
fn build_code_span_delimiter_index(
  tokens : Array[InlineAnalysisToken],
) -> CodeSpanDelimiterIndex {
  let closers : Map[Int32, (Int32, Int32)] = Map([])
  let mut has_angle_open = false
  // The next run of each length, from right to left.
  let next_by_length : Map[Int32, (Int32, Int32)] = Map([])
  for index = tokens.length() - 1; index >= 0; {
    let token = tokens[index]
    if token.kind == AnalysisAngleOpen {
      has_angle_open = true
    }
    if token.kind == AnalysisEscapedBacktick {
      next_by_length[1] = (token.start, token.end)
    }
    guard token.kind == AnalysisBacktick else { continue index - 1 }
    if next_by_length.get(token.end - token.start) is Some(closer) {
      closers[token.start] = closer
    }
    let (run_start, next_index) = match tokens.get(index - 1) {
      Some({ kind: AnalysisEscapedBacktick, start, .. }) => (start, index - 2)
      _ => (token.start, index - 1)
    }
    next_by_length[token.end - run_start] = (run_start, token.end)
    continue next_index
  }
  { closers, has_angle_open, }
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
      links
      .at_opener(start)
      .map_or(0, link => {
        let form = match link.form {
          InlineTargetForm => 0
          FullReferenceForm => 1
          CollapsedReferenceForm => 2
          ShortcutReferenceForm => 3
        }
        (1, form, link.label_closer_start - start, link.suffix_end - start).hash()
      })
    AnalysisRightBracket | AnalysisLeftParen | AnalysisRightParen =>
      if links.unfinished.contains(start) {
        2
      } else {
        0
      }
    AnalysisAngleOpen =>
      inline_autolink_candidate_for_opener(links, start).map_or(0, angle => {
        (5, angle.end - start).hash()
      })
    AnalysisBacktick if delimiters.closers.get(start) is Some((closer, _)) =>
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
  decide : () -> TextLineDecision,
) -> TextLineDecision {
  if try_parse_plain_inline_container(ctx, decide) is Some(stop) {
    return stop
  }
  let next_line = () => {
    match decide() {
      Continue(line) => Some(line.apply(ctx))
      SetextUnderline | Stop => None
    }
  }
  let continue_line = () => next_line() is Some(_)
  let analysis_tokens = ctx.lookahead(() => {
    collect_inline_analysis_tokens(ctx, next_line)
  })
  let delimiters = build_code_span_delimiter_index(analysis_tokens)
  let links = index_inline_links(analysis_tokens, delimiters, is_defined=label => {
    ctx.is_defined(label)
  })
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
    match decide() {
      Continue(line) => ignore(line.apply(ctx))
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
    parse_indexed_inline_container_with_decision(ctx, () => {
      match decide() {
        Some(line) => Continue(line)
        None => Stop
      }
    }),
  )
}

///|
fn parse_indexed_inline_container_without_continuation(ctx : Ctx) -> Unit {
  ignore(parse_indexed_inline_container_with_decision(ctx, () => Stop))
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
  emit_indexed_span(ctx, end, continue_line, () => bump_as_text(ctx))
  advance_delimiter_cursor_past(cursor, end)
}

///|
fn bump_span_punctuation(ctx : Ctx) -> Unit {
  ctx.bump(
    kind=match ctx.peek() {
      Star => @syntax.StarToken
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
  guard delimiters.closers.get(opener_start) is Some((closer_start, closer_end)) else {
    ctx.bump()
    return
  }
  let _ = ctx.node(@syntax.InlineCodeNode, () => {
    ctx.bump()
    emit_indexed_span(ctx, closer_start, continue_line, () => {
      bump_span_punctuation(ctx)
    })
    emit_indexed_span(ctx, closer_end, continue_line, () => {
      ctx.bump(kind=@syntax.BacktickToken)
    })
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
        OrderedListMarker(_) | EscapedDelimiter(_) =>
          ctx.bump(kind=@syntax.TextToken)
        _ => ctx.bump()
      }
    })
  })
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
    LeftBracket =>
      if links.at_opener(ctx.current_range().start.value) is Some(link) {
        parse_link(
          ctx, link, delimiters, links, delimiter_cursor, continue_line,
        )
      } else {
        ctx.bump(kind=@syntax.TextToken)
      }
    LeftParen | RightParen | RightBracket if !links.unfinished.contains(
        ctx.current_range().start.value,
      ) => ctx.bump(kind=@syntax.TextToken)
    // The lexer can still be in raw-block mode after an opener that the parser
    // read as indented code; the lines that follow are ordinary text.
    Text(_) | Indentation(_) | CodeText(_) | HtmlText(_) =>
      ctx.bump(kind=@syntax.TextToken)
    OrderedListMarker(_) => ctx.bump(kind=@syntax.TextToken)
    EscapedDelimiter(_) => ctx.bump()
    _ =>
      // Unexpected inline token — emit as error
      ctx.bump_as_error()
  }
}

///|
/// Parse a link the analysis confirmed: its label, then its target or reference.
fn parse_link(
  ctx : Ctx,
  link : InlineLink,
  delimiters : CodeSpanDelimiterIndex,
  links : InlineLinkDelimiterIndex,
  delimiter_cursor : InlineDelimiterPlanCursor,
  continue_line : () -> Bool,
) -> Unit {
  if at_nesting_limit(ctx) {
    emit_span_as_text(ctx, link.suffix_end, delimiter_cursor, continue_line)
    return
  }
  let key = delimiter_cursor.decisions.reuse_key(
    link.opener_start,
    link.suffix_end,
  )
  ignore(
    ctx.node(@syntax.LinkNode, key~, () => {
      ctx.bump()
      emit_indexed_span(ctx, link.label_closer_start, continue_line, () => {
        parse_inline(ctx, delimiters, links, delimiter_cursor, continue_line)
      })
      ctx.bump()
      if link.form is ShortcutReferenceForm {
        return
      }
      ctx.bump()
      let keeps_parens = link.form is InlineTargetForm
      emit_indexed_span(ctx, link.suffix_end - 1, continue_line, () => {
        match ctx.peek() {
          Star => ctx.bump(kind=@syntax.TextToken)
          LeftParen | RightParen if !keeps_parens =>
            ctx.bump(kind=@syntax.TextToken)
          _ => bump_span_punctuation(ctx)
        }
      })
      ctx.bump()
    }),
  )
  advance_delimiter_cursor_past(
    delimiter_cursor,
    ctx.current_range().start.value,
  )
}

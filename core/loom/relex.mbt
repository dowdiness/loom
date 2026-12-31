// Tokens that the parser had read again, and how they join the tokens that the
// language's lexer produced for the whole source.

///|
/// A stretch of the source that was read again. It is read chunk by chunk as the
/// parser gets there, so leaving early costs nothing.
///
/// It ends where `after` starts: at the end of the range that the parser named,
/// or, if the language's lexer went on behind what the other one read, at the
/// first place where it is back in step with the tokens it produced before.
priv struct Relexed[T] {
  lexer : Lexer[T]
  /// Whether the interrupted lexer goes on behind the first chunk.
  interrupts : Bool
  emit : LexEmitter[T]
  /// The lexer that goes on if the parser has a token read again, as it stands
  /// there: that of the last entry which does not start behind the token.
  readers : Array[(Int32, TokenReader[T])]
  mut reader : TokenReader[T]
  /// The lexer that goes on behind the first chunk, until that has been read.
  /// `None` from the start if the other lexer reads everything.
  mut interrupted : TokenReader[T]?
  /// Whether the tokens go on until they are back in step with the main ones.
  joins_main : Bool
  mut after : TokenPlace[T]
  mut complete : Bool
}

///|
/// A place in a token stream: in `stream`, or in the language's own tokens.
priv struct TokenPlace[T] {
  stream : Relexed[T]?
  index : Int32
}

///|
fn[T] TokenPlace::main(index : Int32) -> TokenPlace[T] {
  { stream: None, index, }
}

///|
/// Text that was read again from a place on, while the parser could still go back.
/// It often looks at some text first, and takes it after a rollback. Then the
/// tokens from the first time serve again.
///
/// These are kept in the context, in the order of `start`. Were they kept in the
/// stream of `place`, that would refer to a stream which refers back to it, and
/// memory would never be freed where references are counted.
priv struct Remembered[T] {
  start : Int32
  place : TokenPlace[T]
  relexed : Relexed[T]
}

///|
/// The index of what is remembered at `place`, or else of the end of all that
/// starts where it does.
fn[T, K, S, N] SyntaxContext::find_remembered(
  self : SyntaxContext[T, K, S, N],
  start : Int32,
  place : TokenPlace[T],
) -> Result[Int32, Int32] {
  let all = self.remembered
  let first = match
    all.binary_search_by(other => if other.start < start { -1 } else { 1 }) {
    Ok(i) | Err(i) => i
  }
  for i = first {
    guard i < all.length() && all[i].start == start else { break Err(i) }
    if all[i].place.is_same(place) {
      break Ok(i)
    }
    continue i + 1
  }
}

///|
/// Forget all if the parser is behind it and cannot go back.
fn[T, K, S, N] SyntaxContext::forget_passed(
  self : SyntaxContext[T, K, S, N],
) -> Unit {
  if self.attempts == 0 &&
    self.remembered.last() is Some(last) &&
    last.start < self.current_byte_offset() {
    self.remembered.clear()
  }
}

///|
fn[T] TokenPlace::is_same(self : TokenPlace[T], other : TokenPlace[T]) -> Bool {
  self.index == other.index &&
  (match (self.stream, other.stream) {
    (None, None) => true
    (Some(stream), Some(other)) => physical_equal(stream, other)
    _ => false
  })
}

///|
fn[T] Relexed::Relexed(
  source_id : @diagnostic.SourceId,
  source : String,
  lexer : Lexer[T],
  start~ : Int32,
  end~ : Int32,
  after~ : TokenPlace[T],
  interrupted? : TokenReader[T],
  joins_main~ : Bool,
) -> Relexed[T] {
  {
    lexer,
    interrupts: interrupted is Some(_),
    emit: LexEmitter::at(source_id, start, end),
    readers: [],
    reader: (lexer.open_reader)(source, end),
    interrupted,
    joins_main,
    after,
    complete: false,
  }
}

///|
fn[T] Relexed::read_chunk(self : Relexed[T]) -> Unit {
  let start = self.emit.pos
  let first = self.emit.tokens.length()
  let next = (self.reader.read)(self.emit)
  guard self.emit.pos > start else {
    abort("a lexer must read at least one code unit")
  }
  let goes_on = self.interrupted.unwrap_or(self.reader)
  if !(self.readers.last() is Some((_, last)) && physical_equal(last, goes_on)) {
    self.readers.push((first, goes_on))
  }
  if self.interrupted is Some(interrupted) {
    self.interrupted = None
    self.reader = interrupted
  } else if next is Some(next) {
    self.reader = next
  }
}

///|
/// How far the source was read for the tokens so far.
fn[T] Relexed::read_end(self : Relexed[T]) -> Int32 {
  self.emit.pos.max(self.emit.extras_run_max)
}

///|
fn[T] Relexed::reader_at(self : Relexed[T], index : Int32) -> TokenReader[T] {
  let last = match
    self.readers.binary_search_by(entry => entry.0.compare(index)) {
    Ok(i) => i
    Err(i) => i - 1
  }
  self.readers[last].1
}

///|
/// Read on in `stream`. Returns `false` when nothing is left to read in it, and
/// its tokens go on at `after`.
fn[T, K, S, N] SyntaxContext::read_on(
  self : SyntaxContext[T, K, S, N],
  stream : Relexed[T],
) -> Bool {
  guard !stream.complete else { return false }
  let at = stream.emit.pos
  if stream.joins_main {
    if at == stream.emit.total {
      stream.after = TokenPlace::main(self.main_tokens.length())
      stream.complete = true
      return false
    }
    if stream.interrupted is None && self.main_token_in_step(stream) is Some(i) {
      stream.after = TokenPlace::main(i)
      stream.complete = true
      return false
    }
  } else if at == stream.emit.total {
    stream.complete = true
    return false
  }
  if stream.joins_main {
    stream.read_chunk()
  } else {
    // As much again as so far: few calls for a long stretch, and little in vain
    // if the parser leaves it early.
    let enough = 2 * stream.emit.tokens.length()
    for ;; {
      stream.read_chunk()
      if stream.emit.tokens.length() >= enough ||
        stream.emit.pos == stream.emit.total {
        break
      }
    }
  }
  true
}

///|
/// The main token that starts where `stream` stands, if the language's lexer stood
/// there in the same way. Moves `after` along, so that all calls together pass
/// each main token once.
fn[T, K, S, N] SyntaxContext::main_token_in_step(
  self : SyntaxContext[T, K, S, N],
  stream : Relexed[T],
) -> Int32? {
  let at = stream.emit.pos
  let starts = self.main_starts
  let mut index = stream.after.index
  while index < starts.length() && starts[index] < at {
    index += 1
  }
  stream.after = TokenPlace::main(index)
  // Tokens without a length share their start with the next one.
  while index < starts.length() && starts[index] == at {
    if (stream.reader.stood_at)(index) {
      return Some(index)
    }
    index += 1
  }
  None
}

///|
/// `place` itself, or the place that follows the end of its stream.
fn[T, K, S, N] SyntaxContext::settle_place(
  self : SyntaxContext[T, K, S, N],
  place : TokenPlace[T],
) -> TokenPlace[T] {
  for place = place {
    guard place.stream is Some(stream) &&
      place.index >= stream.emit.tokens.length() else {
      break place
    }
    if self.read_on(stream) {
      continue place
    } else {
      continue stream.after
    }
  }
}

///|
fn[T, K, S, N] SyntaxContext::place_start(
  self : SyntaxContext[T, K, S, N],
  place : TokenPlace[T],
) -> Int32 {
  match place.stream {
    Some(stream) => stream.emit.starts[place.index]
    None =>
      if place.index < self.main_starts.length() {
        self.main_starts[place.index]
      } else {
        self.source.length()
      }
  }
}

///|
fn[T, K, S, N] SyntaxContext::place_token(
  self : SyntaxContext[T, K, S, N],
  place : TokenPlace[T],
) -> TokenInfo[T]? {
  match place.stream {
    Some(stream) => Some(stream.emit.tokens[place.index])
    None => self.main_tokens.get(place.index)
  }
}

///|
fn[T, K, S, N] SyntaxContext::go_to(
  self : SyntaxContext[T, K, S, N],
  place : TokenPlace[T],
) -> Unit {
  let place = self.settle_place(place)
  self.stream = place.stream
  self.pos = place.index
  match place.stream {
    None => {
      self.tokens = self.main_tokens
      self.starts = self.main_starts
    }
    Some(stream) => {
      self.tokens = stream.emit.tokens[:]
      self.starts = stream.emit.starts[:]
    }
  }
}

///|
/// Go back to a place that the parser has been at.
fn[T, K, S, N] SyntaxContext::return_to(
  self : SyntaxContext[T, K, S, N],
  stream : Relexed[T]?,
  pos : Int32,
) -> Unit {
  if stream is None && self.stream is None {
    self.pos = pos
  } else {
    self.go_to({ stream, index: pos, })
  }
}

///|
/// The first token from here on that `accept` takes, also behind the end of the
/// stretch that was read again. Records that everything up to it was looked at.
fn[T, K, S, N] SyntaxContext::find_token(
  self : SyntaxContext[T, K, S, N],
  accept : (T) -> Bool,
) -> TokenPlace[T] {
  for place = { stream: self.stream, index: self.pos, } {
    guard place.stream is Some(stream) else {
      let tokens = self.main_tokens
      for index = place.index {
        if index < tokens.length() && !accept(tokens[index].token) {
          continue index + 1
        }
        self.record_main_peek(index)
        return TokenPlace::main(index)
      }
    }
    self.record_lookahead_end(stream.read_end())
    let tokens = stream.emit.tokens
    for index in place.index..<tokens.length() {
      if accept(tokens[index].token) {
        return { stream: place.stream, index, }
      }
    }
    continue self.settle_place({ stream: place.stream, index: tokens.length(), })
  }
}

///|
/// Read what comes next with another lexer of the same token type, where only
/// the parser knows how the source has to be read. The current token is dropped,
/// and `peek`, `bump` and all other methods see the new ones.
///
/// - With `until`, the lexer reads the tokens in front of the first one that
///   `until` accepts, trivia included, or everything that is left. They are the
///   whole source to it: it sees the end of the source where they end. Use this
///   when the extent is known and its content is not, as for an embedded
///   language.
/// - Without `until`, the lexer reads one token (or one chunk, if it is a
///   `Lexer::chunked`, or all that is left, if it is a `Lexer::whole_source`) and
///   decides where that ends. The interrupted lexer goes on
///   behind it, in the mode in which it read the current token. Use this when the
///   lexer cannot tell what a token is, as for a regular expression literal or
///   the `>>` that closes two type arguments. The interrupted lexer must be able
///   to go on in the middle of a source, so it cannot be a
///   `Lexer::whole_source`.
///
/// The lexer starts at the current token, behind any trivia. With `immediately`,
/// it starts at the trivia: it may be more than that to the other lexer, as in
/// the text of a template.
///
/// Diagnostics of tokens that were dropped are dropped with them.
///
/// Nothing happens at the end of the source, or if `until` accepts the current
/// token. A rollback of `try_parse` or `lookahead` takes `relex` back, too.
///
/// `lexer` must read the same text in the same way every time: the same call after a
/// rollback can use the tokens from the first time. It does so if it gets the same
/// lexer value, so declare the lexer once instead of building it for each call.
///
/// After an edit, a node with such text inside is reused as a whole or not at
/// all. Nodes that start or end in it are parsed again.
pub fn[T, K, S, N] SyntaxContext::relex(
  self : SyntaxContext[T, K, S, N],
  lexer : Lexer[T],
  until? : (T) -> Bool,
  immediately~ : Bool = false,
) -> Unit {
  if !immediately {
    self.flush_leading_trivia()
  }
  let start = self.current_byte_offset()
  guard self.pos < self.tokens.length() else { return }
  self.forget_passed()
  let place = { stream: self.stream, index: self.pos, }
  let found = self.find_remembered(start, place)
  let known = match found {
    Ok(i) => Some(self.remembered[i].relexed)
    Err(_) => None
  }
  let relexed = if until is Some(until) {
    let after = self.find_token(until)
    let end = self.place_start(after)
    guard end > start else { return }
    match known {
      Some({ interrupts: false, .. } as known) if physical_equal(
          known.lexer,
          lexer,
        ) &&
        known.after.is_same(after) => known
      _ =>
        Relexed(
          self.source_id,
          self.source,
          lexer,
          start~,
          end~,
          after~,
          joins_main=false,
        )
    }
  } else if known is Some({ interrupts: true, .. } as known) &&
    physical_equal(known.lexer, lexer) {
    known
  } else {
    let (reader, end, after, joins_main) = match self.stream {
      Some(stream) =>
        // This one takes the place of `stream`, whose lexer goes on in it.
        (
          Some(stream.reader_at(self.pos)),
          stream.emit.total,
          stream.after,
          stream.joins_main,
        )
      None =>
        (
          (self.main_lexer.reader_at)(self.source, self.pos),
          self.source.length(),
          TokenPlace::main(self.pos),
          true,
        )
    }
    guard reader is Some(interrupted) && interrupted.can_go_on else {
      abort(
        "relex without `until` needs a lexer that can go on inside a source, not a Lexer::whole_source",
      )
    }
    guard end > start else { return }
    Relexed(
      self.source_id,
      self.source,
      lexer,
      start~,
      end~,
      after~,
      interrupted~,
      joins_main~,
    )
  }
  if self.attempts > 0 {
    let entry = { start, place, relexed, }
    match found {
      Ok(i) => self.remembered[i] = entry
      Err(i) => {
        // What starts behind a new place is forgotten: it can be read again, and
        // no entry ever has to be moved.
        self.remembered.truncate(i)
        self.remembered.push(entry)
      }
    }
  }
  self.relexed_at = self.relexed_at.max(start)
  self.go_to({ stream: Some(relexed), index: 0, })
}

///|
/// The parser takes the current token of a stretch that was read again: its
/// diagnostics count, and those that the language's lexer had there do not.
///
/// Both make the open nodes ones that have to be parsed again, since a reused
/// node would not come by here.
fn[T, K, S, N] SyntaxContext::settle_diagnostics(
  self : SyntaxContext[T, K, S, N],
  stream : Relexed[T],
) -> Unit {
  let own = stream.emit.diag_tokens
  guard !own.is_empty() || !self.main_diagnostic_tokens.is_empty() else {
    return
  }
  for i = lower_bound(own[:], self.pos)
      i < own.length() && own[i] == self.pos
      i = i + 1 {
    self.relexed_diagnostics.push(stream.emit.diags[i])
    self.diagnostic_events += 1
  }
  let start = self.starts[self.pos]
  let end = start + self.tokens[self.pos].len
  let replaced_end = if end == self.source.length() {
    self.main_tokens.length()
  } else {
    lower_bound(self.main_starts, end)
  }
  let main = self.main_diagnostic_tokens[:]
  for
    i in lower_bound(main, lower_bound(self.main_starts, start))..<lower_bound(
      main, replaced_end,
    ) {
    self.dropped_diagnostics.push(i)
    self.diagnostic_events += 1
  }
}

///|
/// Diagnostics of lexers come first, then as many of the parser as `max_errors`
/// allows.
///
/// Those of lexers are in the order of the source, whichever lexer they are from:
/// a reused node can bring the parser back to the main tokens earlier than a full
/// parse gets there.
fn[T, K, S, N] SyntaxContext::final_diagnostics(
  self : SyntaxContext[T, K, S, N],
) -> DiagnosticSet {
  let all = if self.dropped_diagnostics.is_empty() &&
    self.relexed_diagnostics.is_empty() {
    self.main_diagnostics[:].to_owned()
  } else {
    let dropped = Set::from_iter(self.dropped_diagnostics.iter())
    let kept = self.relexed_diagnostics.copy()
    for i, d in self.main_diagnostics {
      if !dropped.contains(i) {
        kept.push(d)
      }
    }
    source_order(kept[:]).map(i => kept[i])
  }
  let room = (self.max_errors - all.length()).max(0)
  if self.diagnostics.length() <= room {
    all.append(self.diagnostics[:])
  } else {
    all.append(self.diagnostics[:room])
    let end = self.source.length()
    all.push(
      make_diagnostic(
        self.source_id,
        "parser",
        end,
        end,
        "error limit reached; suppressing further diagnostics",
      ),
    )
  }
  DiagnosticSet::from_array(all)
}

///|
/// The indices of `diagnostics` by where they start, and in the given order
/// where that is the same.
fn source_order(
  diagnostics : ArrayView[@diagnostic.Diagnostic],
) -> Array[Int32] {
  let order = Array::makei(diagnostics.length(), i => i)
  order.sort_by((i, j) => {
    let by_start = diag_start(diagnostics[i]).compare(
      diag_start(diagnostics[j]),
    )
    if by_start == 0 {
      i.compare(j)
    } else {
      by_start
    }
  })
  order
}

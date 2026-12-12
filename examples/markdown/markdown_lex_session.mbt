///|
priv struct CachedLineEnd {
  start : Int32
  end : Int32
}

///|
priv struct SourceCache {
  source : String
  line_facts : LineFactsCache
  mut line_end : CachedLineEnd?
}

///|
/// Session-owned acceleration cache for one Markdown lexer lifecycle.
///
/// Owns only derived per-source acceleration caches (`LineFactsCache` and a
/// single-line end hint). All lexical state that persists across lines lives
/// in `MarkdownLexMode`.
priv struct MarkdownLexSession {
  mut cache : SourceCache?
}

///|
fn MarkdownLexSession::MarkdownLexSession() -> MarkdownLexSession {
  { cache: None, }
}

///|
fn MarkdownLexSession::source_cache(
  self : MarkdownLexSession,
  input : String,
) -> SourceCache {
  match self.cache {
    Some(cache) if physical_equal(cache.source, input) => cache
    _ => {
      let cache : SourceCache = {
        source: input,
        line_facts: LineFactsCache(),
        line_end: None,
      }
      self.cache = Some(cache)
      cache
    }
  }
}

///|
fn SourceCache::line_end_hint(
  self : SourceCache,
  input : String,
  pos : Int32,
  mode : MarkdownLexMode,
) -> Int32? {
  let should_cache_line_end = pos < input.length() &&
    (match mode {
      LineStart => char_at(input, pos) == Some('>')
      BlockQuoteLineStart => true
      _ => false
    })
  if !should_cache_line_end {
    return None
  }
  match self.line_end {
    Some(cached) if pos >= cached.start && pos <= cached.end => Some(cached.end)
    _ => {
      let end = find_line_end(input, pos)
      self.line_end = Some({ start: pos, end, })
      Some(end)
    }
  }
}

///|
fn MarkdownLexSession::step(
  self : MarkdownLexSession,
  input : String,
  pos : Int32,
  mode : MarkdownLexMode,
) -> (@loom.LexStep[Token], MarkdownLexMode) {
  let cache = self.source_cache(input)
  let line_end_hint = cache.line_end_hint(input, pos, mode)
  let (step, next_mode) = lex_step(
    input,
    pos,
    mode,
    line_end_hint,
    cache.line_facts,
  )
  if next_lex_step_offset(step, pos, input) >= input.length() {
    self.cache = None
  }
  (step, next_mode)
}

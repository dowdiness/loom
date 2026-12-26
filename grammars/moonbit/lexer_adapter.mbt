///|
fn is_blank_gap(source : String, start : Int32, end : Int32) -> Bool {
  for i = start; i < end; i = i + 1 {
    let c = source[i]
    if c != ' ' && c != '\t' && c != '\r' && c != '\n' {
      return false
    }
  }
  true
}

///|
fn has_overlapping_diagnostic(
  diags : Array[@diagnostic.Diagnostic],
  start : Int32,
  end : Int32,
) -> Bool {
  for diag in diags {
    for label in diag.labels {
      let r = label.span.range
      if r.start.value < end && start < r.end.value {
        return true
      }
    }
  }
  false
}

///|
fn make_lexer_diagnostic(
  source_id : @diagnostic.SourceId,
  message : String,
  start : Int32,
  end : Int32,
) -> @diagnostic.Diagnostic {
  let range = @diagnostic.TextRange::from_offsets(start, end) catch {
    _ => abort("invalid lexer diagnostic range")
  }
  let span = @diagnostic.SourceSpan(source_id, range)
  let label = @diagnostic.DiagnosticLabel(Primary, span, message~)
  @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("lexer"),
    severity=Error,
    message~,
    code=@diagnostic.DiagnosticCode("moonbitlang/lexer"),
    labels=[label],
  )
}

///|
/// Lex MoonBit source with the official `moonbitlang/lexer` and adapt it
/// to Loom's lossless `LexResult[MoonToken]` (preserving zero-length ASI `TK_SEMI`).
pub fn lex_moonbit(
  source_id : @diagnostic.SourceId,
  source : String,
  name~ : String = "",
) -> @loom.LexResult[MoonToken] {
  let official = @lexer.tokens_from_string_with_utf16_location(
    source,
    comment=true,
    name~,
  )
  let diags : Array[@diagnostic.Diagnostic] = []
  for error in official.errors {
    let (start_pos, end_pos, err) = error
    diags.push(
      make_lexer_diagnostic(
        source_id,
        Show::to_string(err),
        start_pos.cnum,
        end_pos.cnum,
      ),
    )
  }
  let tokens : Array[@loom.TokenInfo[MoonToken]] = []
  let mut cursor = 0
  let total = source.length()
  for triple in official.tokens {
    let (official_token, start_pos, end_pos) = triple
    let tok = MoonToken::from_official(official_token)
    if tok == EOF {
      continue
    }
    let start = start_pos.cnum
    let end = end_pos.cnum
    if start > cursor {
      let gap_tok = if is_blank_gap(source, cursor, start) {
        Whitespace
      } else {
        if !has_overlapping_diagnostic(diags, cursor, start) {
          diags.push(
            make_lexer_diagnostic(source_id, "unlexed source", cursor, start),
          )
        }
        Error
      }
      tokens.push(@loom.TokenInfo(gap_tok, len=start - cursor))
      cursor = start
    }
    let len = if end >= cursor { end - cursor } else { 0 }
    tokens.push(@loom.TokenInfo(tok, len~))
    if end > cursor {
      cursor = end
    }
  }
  if cursor < total {
    let gap_tok = if is_blank_gap(source, cursor, total) {
      Whitespace
    } else {
      if !has_overlapping_diagnostic(diags, cursor, total) {
        diags.push(
          make_lexer_diagnostic(source_id, "unlexed source", cursor, total),
        )
      }
      Error
    }
    tokens.push(@loom.TokenInfo(gap_tok, len=total - cursor))
  }
  @loom.LexResult(tokens[:], diagnostics=@loom.DiagnosticSet(diags[:]))
}

///|
pub fn tokenize(
  source_id : @diagnostic.SourceId,
  source : String,
) -> ReadOnlyArray[@loom.TokenInfo[MoonToken]] {
  lex_moonbit(source_id, source).tokens()
}

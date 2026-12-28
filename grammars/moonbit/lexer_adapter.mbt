///|
/// Matches `moonbitlang/lexer`'s `RE_UNICODE_SPACES1` plus CR/LF so gaps
/// skipped as whitespace by the official lexer are never misclassified as `Error`.
fn is_blank_code_unit(c : UInt16) -> Bool {
  match c {
    0x0009
    | 0x000A
    | 0x000B
    | 0x000C
    | 0x000D
    | 0x0020
    | 0x00A0
    | 0x1680
    | 0x2000..<=0x200A
    | 0x202F
    | 0x205F
    | 0x3000
    | 0xFEFF => true
    _ => false
  }
}

///|
fn is_blank_gap(source : String, start : Int32, end : Int32) -> Bool {
  for i = start; i < end; i = i + 1 {
    if !is_blank_code_unit(source[i]) {
      return false
    }
  }
  true
}

///|
fn gap_token(source : String, start : Int32, end : Int32) -> MoonToken {
  if is_blank_gap(source, start, end) {
    Whitespace
  } else {
    Error
  }
}

///|
/// Lex MoonBit source with the official `moonbitlang/lexer` and emit Loom's
/// lossless token stream (including zero-length ASI `TK_SEMI`) and bounded
/// diagnostics through a coordinate-frame-pure `LexEmitter`.
fn lex_moonbit_into(
  source : String,
  emit : @loom.LexEmitter[MoonToken],
  name~ : String = "",
) -> Unit {
  let official = @lexer.tokens_from_string_with_utf16_location(
    source,
    comment=true,
    name~,
  )
  let total = source.length()
  for error in official.errors {
    let (start_pos, end_pos, err) = error
    let start = if start_pos.cnum < 0 {
      0
    } else if start_pos.cnum > total {
      total
    } else {
      start_pos.cnum
    }
    let end = if end_pos.cnum < start {
      start
    } else if end_pos.cnum > total {
      total
    } else {
      end_pos.cnum
    }
    // The official lexer ends an illegal non-BMP character after its first code
    // unit. Extend the range to the whole character.
    let end = if end > start {
      end - 1 + @loom.LexCursor(source, base=end - 1).next_cu_len(0)
    } else {
      end
    }
    emit.diagnostic(
      offset=start,
      len=end - start,
      message=Show::to_string(err),
      code=@diagnostic.DiagnosticCode("moonbitlang/lexer"),
    )
  }
  let mut cursor = 0
  for triple in official.tokens {
    let (official_token, start_pos, end_pos) = triple
    let tok = MoonToken::from_official(official_token)
    if tok == EOF {
      continue
    }
    let start = start_pos.cnum
    let end = end_pos.cnum
    if start > cursor {
      emit.token(gap_token(source, cursor, start), len=start - cursor)
      cursor = start
    }
    let len = if end >= cursor { end - cursor } else { 0 }
    if len == 0 {
      emit.zero_token(tok)
    } else {
      emit.token(tok, len~)
    }
    if end > cursor {
      cursor = end
    }
  }
  if cursor < total {
    emit.token(gap_token(source, cursor, total), len=total - cursor)
  }
}

///|
/// Lex MoonBit source with the official `moonbitlang/lexer` and adapt it
/// to Loom's lossless `LexResult[MoonToken]` (preserving zero-length ASI `TK_SEMI`).
pub fn lex_moonbit(
  source_id : @diagnostic.SourceId,
  source : String,
  name~ : String = "",
) -> @loom.LexResult[MoonToken] {
  @loom.Lexer::whole_source((src, emit) => lex_moonbit_into(src, emit, name~)).lex(
    source,
    source_id~,
  )
}

///|
pub fn tokenize(
  source_id : @diagnostic.SourceId,
  source : String,
) -> ReadOnlyArray[@loom.TokenInfo[MoonToken]] {
  lex_moonbit(source_id, source).tokens()
}

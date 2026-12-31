// Reading a source with a lexer from any place in it, for `SyntaxContext::relex`.

///|
/// Reads one chunk of tokens after another, from wherever the emitter stands.
/// A reader never changes, so a place in a token stream can be kept as the
/// reader that stood there.
priv struct TokenReader[T] {
  /// Read a chunk, and return the reader for the next one if it differs.
  read : (LexEmitter[T]) -> TokenReader[T]?
  /// Whether the language's lexer stood just like this at one of its tokens, so
  /// that the reader would produce the same tokens from there on.
  stood_at : (Int32) -> Bool
  /// Whether it can go on in the middle of a source. A `Lexer::whole_source` starts
  /// at the beginning of one.
  can_go_on : Bool
}

///|
/// The language's lexer as it stood at one of its tokens, given the source. A
/// token inside a chunk has the reader of the chunk. `None` if the lexer can only
/// read a source as a whole.
priv struct MainLexer[T] {
  reader_at : (String, Int32) -> TokenReader[T]?
}

///|
fn[T] MainLexer::whole_source() -> MainLexer[T] {
  { reader_at: (_, _) => None, }
}

///|
fn[T : TokenKinds] stateless_reader(
  step : (LexCursor) -> LexStep[T],
  source : String,
  end : Int32,
) -> TokenReader[T] {
  let cursor = LexCursor::bounded(source, end)
  {
    read: emit => {
      read_stateless(step, cursor, emit)
      None
    },
    stood_at: _ => true,
    can_go_on: true,
  }
}

///|
/// Reads on in `mode`. `main_modes` are those in which the language's lexer stood
/// at its tokens, if this is that lexer.
fn[T, M : Eq] ChunkedState::reader(
  self : ChunkedState[T, M],
  cursor : LexCursor,
  mode : M,
  main_modes : ArrayView[M?],
) -> TokenReader[T] {
  {
    read: emit => {
      let next = self.read_chunk(cursor, mode, emit)
      if next == mode {
        None
      } else {
        Some(self.reader(cursor, next, main_modes))
      }
    },
    stood_at: index => {
      (self.can_resume)(mode) &&
      main_modes.get(index) is Some(Some(other)) &&
      other == mode
    },
    can_go_on: true,
  }
}

///|
fn[T, M : Eq] ChunkedState::reader_at(
  self : ChunkedState[T, M],
  modes : ArrayView[M?],
  source : String,
  index : Int32,
) -> TokenReader[T] {
  for index = index {
    match modes[index] {
      Some(mode) =>
        break self.reader(
          LexCursor::bounded(source, source.length()),
          mode,
          modes,
        )
      None => continue index - 1
    }
  }
}

///|
fn[T] whole_source_reader(
  lex : (String, LexEmitter[T]) -> Unit,
  source : String,
  end : Int32,
) -> TokenReader[T] {
  {
    read: emit => {
      let start = emit.pos
      let part : LexEmitter[T] = LexEmitter::at(emit.source_id, 0, end - start)
      lex(source.unsafe_view(start~, end~).to_owned(), part)
      guard part.pos == end - start else {
        abort("lexer tokens must cover the source exactly")
      }
      part.end_chunk(0, 0)
      let first = emit.tokens.length()
      for i, info in part.tokens {
        emit.tokens.push(info)
        emit.starts.push(start + part.starts[i])
      }
      for i, d in part.diags {
        emit.diags.push(shift_diagnostic(emit.source_id, d, start))
        emit.diag_tokens.push(first + part.diag_tokens[i])
      }
      emit.pos = end
      None
    },
    stood_at: _ => false,
    can_go_on: false,
  }
}

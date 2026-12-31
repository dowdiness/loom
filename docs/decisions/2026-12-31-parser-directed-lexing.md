# ADR: Parser-Directed Lexing (`SyntaxContext::relex`)

**Date:** 2026-12-31
**Status:** Proposed
**Issue / PR:** [#1119](https://github.com/dowdiness/loom/issues/1119)

## Context

A Loom lexer reads the whole source before the parser runs. Its modes let it
track what it can see itself, such as an open comment. Some text can only be
split by someone who knows the grammar:

- `/` divides or starts a regular expression literal.
- `>>` is a shift or closes two type arguments.
- The text of a template goes on behind the `}` that ends the code inside it.
- An embedded language has its own tokens, and only the parser knows that it is
  allowed here.
- What a line means depends on the block that it belongs to.

Without help from Loom, a grammar has two ways out. It can repeat parser rules in
its lexer, where the two copies drift apart, or it can take wrong tokens and
repair the tree later.

## Decision

`SyntaxContext` gets one method:

```moonbit nocheck
ctx.relex(lexer, until? : (T) -> Bool, immediately? : Bool = false)
```

It reads what comes next with another `Lexer[T]`. From then on, `peek`, `bump`,
and all other methods see the new tokens. There are two ways to say where it
ends, because there are two kinds of knowledge:

- **The parser knows the extent (`until`).** The other lexer reads the text in
  front of the first accepted token as a whole source.
- **The other lexer finds the end (no `until`).** It reads one token, or one
  chunk. The interrupted lexer goes on behind it, in the mode in which it read
  the token that was replaced. Once the language's lexer is back in step with its
  earlier tokens, those are used again.

Calls nest: the parser may call `relex` in text that was already read again.
Without `until`, the new tokens then take the place of the rest of that text, so
that repeated calls do not pile up.

### What is reused after an edit

**A node is reused only if it starts and ends in the language's own tokens.** A
node with a regular expression or a whole embedded text inside is reused. A node
that starts or ends within text that was read again is parsed again.

A reused node that had text read again must also lie outside of what the
language's lexer read again after the edit, with everything that it looked at.
Outside of that, the tokens are the same, and so are the modes behind them and the
diagnostics. An unchanged token alone would not show that.

What the other lexer looked at counts as looked at by every node that looks at its
tokens.

Diagnostics of lexers come first, in the order of the source, whichever lexer they
are from. The error limit counts only what is left in the end.

## Rationale

- **A lexer is the argument, not a step function or a length.** Any `Lexer[T]`
  works, whichever way it was built. A length would make grammars measure text
  that their tokens already delimit, and a second kind of lexer would need its
  own rules for modes, read extents, and errors.
- **No separate method for each use.** Splitting a token, emitting a line as one
  token, and looking at the rest of a line can all be written with `relex`.
  Prototypes had methods for the last two. With them, a first Markdown
  parser was up to 1.7 times as fast. Users would have had to learn when to use which,
  and most of that difference went away once the grammar called `relex` only where
  it had to.
- **`until` is optional instead of a second method.** Both forms do the same
  thing and differ only in who decides where it ends.
- **A predicate on tokens, not a position.** It cannot end inside a token, so the
  interrupted tokens go on where the range ends, without being read again.
- **No reuse inside text that was read again.** It was built and dropped. Each
  node then depends on who read it, in which mode, how far, up to which end, and
  on who goes on behind it. A review found seven cases in which an incremental
  parse differed from a full one. There is little to gain: such text is lexed
  again on every parse that gets there anyway, so reuse would only save a part of
  the time.
- **The parser does not set the mode of the main lexer.** Then no token behind
  the current one could be known before the parser gets there, and an edit could
  not be read again on its own.

## Consequences

- Both lexers have the same token type. An embedded language with its own token
  type needs a lexer that maps it into the host's. For a separate tree, use
  `Language::parse_slice` or `AnchoredParser`.
- Without `until`, the interrupted lexer must be able to go on inside a source.
  `relex` aborts if it is a `Lexer::whole_source`.
- A diagnostic of a lexer belongs to a token, not to a place, and is kept or
  dropped with it. This also mends edits in grammars without `relex`: a
  diagnostic without a length at the end of a token could be lost or doubled.
- An edit inside a large embedded text parses all of it again. If that is too
  slow, parse it on its own with `AnchoredParser`, which is incremental.
- If the language's lexer is a `Lexer::whole_source`, every edit reads all of it
  again, so no node that called `relex` is reused.
- If the language's lexer is in a mode for which `can_resume` is false when it
  goes on, it is not back in step before that mode ends, or not before the end of
  the source. Until then, nodes are parsed again.
- Text that the parser looks at and then takes after a rollback is read once, as long
  as it asks for the same lexer again. A lexer should therefore be declared once, not
  built for each call. Those tokens are kept as long as the parser can go back,
  so one `try_parse` around a whole document keeps all of them.
- Grammars that never call `relex` pay for the check whether tokens were read
  again. On JS, cold parses of 100 KB Markdown documents take up to 1.07 times
  as long. The MarkdownIR Performance Guard passes on JS and wasm-gc.
- `relex` is not free either. Markdown on `relex` gives the right trees, but cold parses
  of text with markup take 1.1 to 1.5 times as long
  ([ADR](2026-12-31-markdown-block-structure-before-inline.md)). Grammars should
  leave to their main lexer what it can decide.

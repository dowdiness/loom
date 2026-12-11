# `dowdiness/css-example`

CSS declaration-list parser example built on `dowdiness/loom` 1.0 with
`loomgen`-generated `Token` / `SyntaxKind` implementations and a hand-written
`@loom.SyntaxContext` recursive-descent parser.

## Grammar

```text
Stylesheet = Rule*
Rule       = Ident '{' Decls '}'
Decls      = Decl*           (recovering until '}')
Decl       = Ident ':' (Ident | Number)* ';'
```

## Generation

Regenerate `token/token_impls.g.mbt` and `syntax/syntax_kind.mbt` via `loomgen`:

```bash
moon run loomgen --target native -- \
  examples/css/token/token.mbt \
  --term examples/css/term_kind.mbt \
  examples/css/token examples/css/syntax
```

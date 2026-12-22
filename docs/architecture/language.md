# Lambda Calculus Example Language

`grammars/lambda` is Loom's reference grammar. It implements a small functional language with MoonBit-style declarations, arrow lambdas, conditionals, and brace-delimited blocks.

## Syntax

```
SourceFile  ::= Definition* Expression?
Definition  ::= 'let' Identifier '=' Expression
              | 'fn' Identifier ParamList Block
ParamList   ::= '(' Identifier (',' Identifier)* ')'

Expression  ::= BinaryOp
BinaryOp    ::= Application (('+' | '-') Application)*
Application ::= Atom Atom*
Atom        ::= Integer
              | Identifier
              | ParamList '=>' Expression
              | ParamList '=>' Block
              | 'if' Expression 'then' Expression 'else' Expression
              | '(' Expression ')'
              | Block
              | '_'

Block       ::= '{' Definition* Expression? '}'
```

Named `fn` definitions require brace-delimited bodies, giving incremental parsing a clear right boundary. Anonymous arrows accept either a single expression or a block.

Legacy `λ` and `\` characters are still tokenized so the parser can emit clear diagnostics, though they are rejected syntax.

## Precedence (Lowest to Highest)

1. `if ... then ... else ...`
2. Arrow lambdas `(x) => body`
3. Binary operators `+`, `-` (left-associative)
4. Function application (left-associative)
5. Atoms (integers, identifiers, parentheses, blocks, holes `_`)

## Examples

| Source | Lowered `Term` |
|--------|----------------|
| `(x) => x` | `Lam("x", Var("x"))` |
| `(f, x) => f (f x)` | `Lam("f", Lam("x", App(Var("f"), App(Var("f"), Var("x")))))` |
| `1 + 2` | `Bop(Plus, Int(1), Int(2))` |
| `f x` | `App(Var("f"), Var("x"))` |
| `if x then y else z` | `If(Var("x"), Var("y"), Var("z"))` |
| `(x) => { let y = x; y }` | `Lam("x", Module([("y", Var("x"))], Var("y")))` |

For exact `Token` and `Term` signatures, see [`grammars/lambda/README.mbt.md`](../../grammars/lambda/README.mbt.md).

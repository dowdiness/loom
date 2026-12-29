///|
/// A document is a list of statements that end with `;`. An item is one of
///
/// - `:name` a definition;
/// - `name` a use, whose node kind is chosen after asking (`node_as`);
/// - `=name` a use that asks in the statement and opens the node afterwards;
/// - `^name` a use that asks inside `wrap`;
/// - `&name` a use that asks inside `lookahead`, from a node that is dropped;
/// - `?name` a use that asks inside `try_parse` and gives up if undefined;
/// - `%name` a use in a node that takes a following `,` only if defined, inside
///   a `try_parse` that gives up unless `!` or `;` comes next;
/// - `~name` the same, but giving up before anything is consumed;
/// - `name+name+...` uses that ask inside one `wrap` per `+`;
/// - `#name * *` a starred node with a use, wrapped in one more per `*`, so that
///   `node` can reuse a wrapper;
/// - `(items)` a group.
///
/// Every use of a defined name becomes a `RefNode`.
#derive(Eq, @debug.Debug)
enum DefTok {
  Name
  Mark(Char)
  Eof
  Err
}

///|
impl Show for DefTok with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
impl @loom.TokenKinds for DefTok with fn eof() {
  Eof
}

///|
impl @loom.TokenKinds for DefTok with fn error() {
  Err
}

///|
#derive(Eq, @debug.Debug)
enum DefKind {
  Root
  ErrorNode
  NameTok
  MarkTok
  Statement
  Definition
  UseNode
  RefNode
  Group
  Starred
  Wrapped
  Trial
}

///|
impl @seam.ToRawKind for DefKind with fn to_raw(self) {
  @seam.RawKind(
    match self {
      Root => 0
      ErrorNode => 1
      NameTok => 2
      MarkTok => 3
      Statement => 4
      Definition => 5
      UseNode => 6
      RefNode => 7
      Group => 8
      Wrapped => 9
      Trial => 10
      Starred => 11
    },
  )
}

///|
impl @loom.SyntaxKinds for DefKind with fn root() {
  Root
}

///|
impl @loom.SyntaxKinds for DefKind with fn error() {
  ErrorNode
}

///|
let def_lexer : @loom.Lexer[DefTok] = @loom.Lexer::stateless(cur => {
  let c = cur.at(0)
  if c >= 'a' && c <= 'z' {
    Token(Name, len=cur.skip_while(1, ch => ch >= 'a' && ch <= 'z'))
  } else {
    Token(Mark(c.to_int().unsafe_to_char()), len=1)
  }
})

///|
type DefCtx = @loom.SyntaxContext[DefTok, DefKind, Unit, Unit]

///|
fn skip_spaces(ctx : DefCtx) -> Unit {
  while ctx.at(Mark(' ')) {
    ctx.bump()
  }
}

///|
fn asks_defined(ctx : DefCtx) -> Bool {
  ctx.at(Name) && ctx.is_defined(ctx.current_text().to_owned())
}

///|
fn parse_use(ctx : DefCtx) -> DefKind {
  let defined = asks_defined(ctx)
  ctx.bump()
  if defined {
    RefNode
  } else {
    UseNode
  }
}

///|
fn parse_def_item(ctx : DefCtx) -> Unit {
  match ctx.peek() {
    Mark(':') =>
      ignore(
        ctx.node(Definition, () => {
          ctx.bump()
          ignore(ctx.eat(Name))
        }),
      )
    Name => {
      let first = ctx.node_as([UseNode, RefNode], () => parse_use(ctx))
      for sum = first; ctx.at(Mark('+')); {
        continue ctx.wrap(sum, Wrapped, () => {
            ctx.bump()
            if ctx.at(Name) {
              ignore(ctx.node_as([UseNode, RefNode], () => parse_use(ctx)))
            }
          })
      }
    }
    Mark('#') => {
      ctx.bump()
      let inner = ctx.node(Starred, () => {
        if ctx.at(Name) {
          ignore(ctx.node_as([UseNode, RefNode], () => parse_use(ctx)))
        }
      })
      let at_star = () => {
        ctx.lookahead(() => {
          skip_spaces(ctx)
          ctx.at(Mark('*'))
        })
      }
      for group = inner; at_star(); {
        continue ctx.wrap(group, Starred, () => {
            skip_spaces(ctx)
            ctx.bump()
          })
      }
    }
    Mark('~') => {
      ctx.bump()
      if ctx.try_parse(() => {
          ignore(
            ctx.node(Trial, () => {
              guard asks_defined(ctx) else { raise @loom.Backtrack }
              ignore(ctx.node(RefNode, () => ctx.bump()))
            }),
          )
        })
        is None {
        ignore(ctx.eat(Name))
      }
    }
    Mark('=') => {
      ctx.bump()
      if asks_defined(ctx) {
        ignore(ctx.node(RefNode, () => ctx.bump()))
      } else {
        ignore(ctx.eat(Name))
      }
    }
    Mark('^') => {
      let mark = ctx.node(UseNode, () => ctx.bump())
      ignore(
        ctx.wrap(mark, Wrapped, () => {
          if asks_defined(ctx) {
            ignore(ctx.node(RefNode, () => ctx.bump()))
          } else {
            ignore(ctx.eat(Name))
          }
        }),
      )
    }
    Mark('&') => {
      let defined : Ref[Bool] = Ref(false)
      ctx.lookahead(() => {
        ctx.bump()
        ignore(ctx.node(Trial, () => defined.val = asks_defined(ctx)))
      })
      ctx.bump()
      if defined.val {
        ignore(ctx.node(RefNode, () => ctx.bump()))
      } else {
        ignore(ctx.eat(Name))
      }
    }
    Mark('?') =>
      if ctx.try_parse(() => {
          ignore(
            ctx.node(Trial, () => {
              ctx.bump()
              guard asks_defined(ctx) else { raise @loom.Backtrack }
              ignore(ctx.node(RefNode, () => ctx.bump()))
            }),
          )
        })
        is None {
        ctx.bump()
        ignore(ctx.eat(Name))
      }
    Mark('%') =>
      if ctx.try_parse(() => {
          ignore(
            ctx.node(Trial, () => {
              ctx.bump()
              guard ctx.at(Name) else { raise @loom.Backtrack }
              ignore(
                ctx.node_as([UseNode, RefNode], () => {
                  guard asks_defined(ctx) else {
                    ctx.bump()
                    return UseNode
                  }
                  ctx.bump()
                  skip_spaces(ctx)
                  ignore(ctx.eat(Mark(',')))
                  RefNode
                }),
              )
              skip_spaces(ctx)
              guard ctx.at(Mark('!')) || ctx.at(Mark(';')) else {
                raise @loom.Backtrack
              }
            }),
          )
        })
        is None {
        ctx.bump()
        ignore(ctx.eat(Name))
      }
    Mark('(') =>
      ignore(
        ctx.node(Group, () => {
          ctx.bump()
          while !ctx.at_eof() && !ctx.at(Mark(')')) && !ctx.at(Mark(';')) {
            parse_def_item(ctx)
          }
          ignore(ctx.eat(Mark(')')))
        }),
      )
    _ => ctx.bump()
  }
}

///|
/// Names of all definitions, also those in groups.
fn def_names(root : @seam.CstNode) -> Set[String] {
  let names : Set[String] = Set([])
  letrec visit = fn(node : @seam.CstNode) -> Unit {
    if node.kind() == @seam.ToRawKind::to_raw(Definition) {
      let name = node.text()[1:].to_owned()
      if name != "" {
        names.insert(name)
      }
    }
    for element in node.elements() {
      // A wrapper holds uses only, and a chain of them can be deep.
      if element is Node(child) &&
        child.kind() != @seam.ToRawKind::to_raw(Wrapped) {
        visit(child)
      }
    }
  }
  visit(root)
  names
}

///|
/// The language, and the text at which each parsed statement began.
fn def_language(
  reuse_threshold~ : Int32 = 0,
  definitions~ : @loom.Definitions = @loom.Definitions(names=def_names),
) -> (@loom.Language[DefTok, DefKind], Array[String]) {
  let parsed : Array[String] = []
  let language : @loom.Language[DefTok, DefKind] = @loom.Language(
    lexer=def_lexer,
    token_kind=tok => {
      match tok {
        Name => NameTok
        Mark(_) => MarkTok
        Eof | Err => ErrorNode
      }
    },
    reuse_threshold~,
    definitions~,
    parse=ctx => {
      while !ctx.at_eof() {
        skip_spaces(ctx)
        ignore(
          ctx.node(Statement, () => {
            let prefix = if ctx.collecting_definitions() {
              "collect "
            } else {
              ""
            }
            parsed.push(prefix + ctx.current_text().to_owned())
            while !ctx.at_eof() && !ctx.at(Mark(';')) {
              parse_def_item(ctx)
            }
            ignore(ctx.eat(Mark(';')))
          }),
        )
      }
    },
  )
  (language, parsed)
}

///|
/// Text of the `RefNode`s in document order.
fn refs(snapshot : @loom.ParseSnapshot) -> Array[String] {
  let found : Array[String] = []
  letrec visit = fn(node : @seam.CstNode) -> Unit {
    if node.kind() == @seam.ToRawKind::to_raw(RefNode) {
      found.push(node.text())
    }
    for element in node.elements() {
      if element is Node(child) {
        visit(child)
      }
    }
  }
  visit(snapshot.syntax.cst_node())
  found
}

///|
fn replacing(
  source : String,
  old : String,
  new : String,
) -> @text_change.ChangeSet raise {
  guard source.find(old) is Some(start) else { fail("no \{old} in \{source}") }
  @text_change.ChangeSet::replace(
    old_length=source.length(),
    start~,
    end=start + old.length(),
    text=new,
  )
}

///|
test "a definition counts for uses in front of it and behind it" {
  let (language, parsed) = def_language()
  let source = "a b; :a; a;"
  assert_eq(refs(language.parse_once(source)), ["a", "a"])
  assert_eq(parsed, ["collect a", "collect :", "collect a", "a", ":", "a"])
  assert_eq(refs(@loom.Parser(source, language).snapshot()), ["a", "a"])
}

///|
test "a document that cannot define anything is parsed once" {
  let (language, parsed) = def_language(
    definitions=@loom.Definitions(names=def_names, may_occur=source => {
      source.contains(":")
    }),
  )
  let parser = @loom.Parser("a; b;", language)
  assert_eq(parsed, ["a", "b"])
  let snapshot = parser.apply_changes(
    replacing(parser.snapshot().source, "b;", "b; :a;"),
  )
  assert_eq(refs(snapshot), ["a"])
  let snapshot = parser.apply_changes(replacing(snapshot.source, ":", ""))
  assert_eq(refs(snapshot), [])
}

///|
test "an edited definition parses again only the statements that asked for it" {
  let (language, parsed) = def_language()
  let parser = @loom.Parser("a; b; (a); :x; c;", language)
  let step = (old, new) => {
    parsed.clear()
    let source = parser.snapshot().source
    parser.apply_changes(replacing(source, old, new))
  }
  // Added: both statements asked for `a` in vain.
  let added = step(":x", ":a")
  assert_eq(refs(added), ["a", "a"])
  assert_eq(parsed, [":", "a", "("])
  // An edit elsewhere leaves the definition alone.
  let elsewhere = step("c", "d")
  assert_eq(refs(elsewhere), ["a", "a"])
  assert_eq(parsed, ["d"])
  // Renamed: `a` goes away and `b` appears. The nodes that ask were reused
  // since they were parsed.
  assert_eq(refs(step(":a", ":b")), ["b"])
  assert_eq(parsed, [":", "a", "b", "("])
  // Removed.
  assert_eq(refs(step(":b;", "")), [])
}

///|
test "a second definition of a name changes nothing" {
  let (language, parsed) = def_language()
  let parser = @loom.Parser("a; :a; :a;", language)
  parsed.clear()
  let source = parser.snapshot().source
  let snapshot = parser.apply_changes(replacing(source, ":a; ", ""))
  assert_eq(refs(snapshot), ["a"])
  assert_true(!parsed.contains("a"))
}

///|
test "every way to ask is parsed again when the answer changes" {
  for threshold in [0, 1000] {
    let (language, _) = def_language(reuse_threshold=threshold)
    for
      use_ in [
        "a", "=a", "^a", "&a", "?a", "%a,", "~a", "b+a", "a+b+b", "#a *", "#a * *",
        "(a)", "((=a) ?a)",
      ] {
      let parser = @loom.Parser(use_ + "; :x;", language)
      assert_eq(refs(parser.snapshot()), [])
      let defined = parser.apply_changes(
        replacing(parser.snapshot().source, ":x", ":a"),
      )
      assert_true(!refs(defined).is_empty())
      assert_true(defined.syntax == language.parse_once(defined.source).syntax)
      let undefined = parser.apply_changes(
        replacing(defined.source, ":a", ":x"),
      )
      assert_eq(refs(undefined), [])
      assert_true(
        undefined.syntax == language.parse_once(undefined.source).syntax,
      )
    }
  }
}

///|
test "a reused node that is rolled back leaves its question behind" {
  let (language, _) = def_language()
  let parser = @loom.Parser("%a !; :x;", language)
  // The node for `a` is reused, but `,` makes the trial give up.
  let given_up = parser.apply_changes(
    replacing(parser.snapshot().source, "!", ","),
  )
  assert_true(given_up.syntax == language.parse_once(given_up.source).syntax)
  // With a definition, the node takes the `,` and the trial succeeds.
  let defined = parser.apply_changes(replacing(given_up.source, ":x", ":a"))
  assert_eq(refs(defined), ["a ,"])
}

///|
test "a wrapper around a reused node keeps the question of that node" {
  let (language, _) = def_language()
  let parser = @loom.Parser("#a  ; :x;", language)
  let step = (old, new) => {
    parser.apply_changes(replacing(parser.snapshot().source, old, new))
  }
  // The node around `a` is reused, and the wrapper around it is new.
  ignore(step(";", "*;"))
  let defined = step(":x", ":a")
  assert_eq(refs(defined), ["a"])
  assert_true(defined.syntax == language.parse_once(defined.source).syntax)
}

///|
test "only a committed draft changes the names" {
  let (language, _) = def_language()
  let parser = @loom.Parser("a; :x; c;", language)
  let source = parser.snapshot().source
  let draft = parser.draft_changes(replacing(source, ":x", ":a"))
  assert_eq(refs(parser.apply_changes(replacing(source, "c", "a"))), [])
  assert_true(draft.syntax == language.parse_once("a; :a; c;").syntax)
  let source = parser.snapshot().source
  let committed = parser.draft_changes(replacing(source, ":x", ":a")).commit()
  assert_eq(refs(committed), ["a", "a"])
  let edited = parser.apply_changes(replacing(committed.source, "a;", "a b;"))
  assert_eq(refs(edited), ["a", "a"])
}

///|
test "replacing the whole source starts from its own names" {
  let (language, _) = def_language()
  let parser = @loom.Parser("a; :a;", language)
  assert_eq(refs(parser.replace_source("a; b; :b;")), ["b"])
  let source = parser.snapshot().source
  assert_eq(refs(parser.apply_changes(replacing(source, ":b", ":a"))), ["a"])
}

///|
test "incremental parses with definitions equal full parses" {
  let pieces : ReadOnlyArray[String] = [
    ":a", ":b", ":", "a", "b", " ", ";", "; ", "=a", "^b", "&a", "?a", "?b", "~a",
    "~b", "+", "#a", "#b", " *", "%a", "%b", ",", "!", "(", ")", "ab",
  ]
  let mut seed = 1143U
  let random = (n : Int32) => {
    seed = seed * 1664525U + 1013904223U
    ((seed >> 8) % n.reinterpret_as_uint()).reinterpret_as_int()
  }
  let text = max => {
    let out = StringBuilder()
    for _ in 0..<random(max) {
      out.write_string(pieces[random(pieces.length())])
    }
    out.to_string()
  }
  let mut changed_answers = 0
  let mut reused = 0
  for document in 0..<400 {
    let (language, _) = def_language(reuse_threshold=document % 4)
    let parser = @loom.Parser(text(30), language)
    for _ in 0..<12 {
      let before = parser.snapshot()
      let source = before.source
      let start = random(source.length() + 1)
      let end = (start + random(4)).min(source.length())
      let changes = @text_change.ChangeSet::replace(
        old_length=source.length(),
        start~,
        end~,
        text=text(3),
      )
      let after = match random(3) {
        0 => parser.draft_changes(changes).commit()
        1 => {
          // A dropped draft must leave no trace.
          ignore(parser.draft_changes(changes))
          parser.apply_changes(changes)
        }
        _ => parser.apply_changes(changes)
      }
      let full = language.parse_once(after.source)
      if after.syntax != full.syntax || after.diagnostics != full.diagnostics {
        fail("\{source.escape()} -> \{after.source.escape()}")
      }
      reused += after.reuse_count
      if after.reuse_count > 0 &&
        def_names(before.syntax.cst_node()) !=
        def_names(after.syntax.cst_node()) {
        changed_answers += 1
      }
    }
  }
  // The edits must exercise what the test is about.
  assert_true(changed_answers > 300)
  assert_true(reused > 5000)
}

///|
test "a long chain of wraps is searched without recursion" {
  let (language, _) = def_language()
  let parser = @loom.Parser("a" + "+b".repeat(10000) + "; :x;", language)
  let source = parser.snapshot().source
  let snapshot = parser.apply_changes(replacing(source, ":x", ":a"))
  // `a` is the innermost node on the left.
  let first = for node = snapshot.syntax.cst_node() {
    match node.elements()[0] {
      Node(child) => continue child
      Token(_) => break node
    }
  }
  assert_eq(first.kind(), @seam.ToRawKind::to_raw(RefNode))
  assert_eq(first.text(), "a")
}

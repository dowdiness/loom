///|
using @quickcheck {
  check,
  classify,
  collect,
  elements,
  frequency,
  int_range,
  one_of,
  pure,
  sized,
  trait Arbitrary,
  trait Shrink,
}

///|
fn pretty_roundtrip_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-pretty-roundtrip")
}

///|
/// Generator for well-formed, roundtrippable lambda terms (excludes LetDef,
/// Error, Unbound, and Hole so QuickCheck never discards cases). Unit appears
/// only as a definition initializer or a module body: elsewhere its source
/// `{}` reads back as the block `Module([], Unit)`.
fn roundtrip_term_gen(depth : Int32) -> @quickcheck.Generator[@ast.Term] {
  let name_gen = elements(["x", "y", "f", "n"])
  let int_gen = int_range(0, 100, inclusive=false).map(n => @ast.Term::Int(n))
  let var_gen = name_gen.map(name => @ast.Term::Var(name))
  if depth <= 0 {
    one_of([int_gen, var_gen])
  } else {
    let sub = roundtrip_term_gen(depth - 1)
    let bop_gen = one_of([pure(@ast.Bop::Plus), pure(@ast.Bop::Minus)])
    let module_gen = int_range(1, 4, inclusive=false).flat_map(num_defs => {
      let names = ["x", "y", "f", "n"]
      let sub_or_unit = frequency([(4, sub), (1, pure(@ast.Term::Unit))])
      sub_or_unit
      .array_with_size(num_defs)
      .zip_with(sub_or_unit, (inits, body) => {
        let defs : Array[(@ast.VarName, @ast.Term)] = []
        for i, init in inits {
          defs.push((names[i % names.length()], init))
        }
        @ast.Term::Module(ReadOnlyArray::from_array(defs), body)
      })
    })
    frequency([
      (2, int_gen),
      (2, var_gen),
      (3, name_gen.zip_with(sub, (name, body) => @ast.Term::Lam(name, body))),
      (3, sub.zip_with(sub, (f, x) => @ast.Term::App(f, x))),
      (2, bop_gen.zip_with3(sub, sub, (op, l, r) => @ast.Term::Bop(op, l, r))),
      (2, sub.zip_with3(sub, sub, (c, t, e) => @ast.Term::If(c, t, e))),
      (3, module_gen),
    ])
  }
}

///|
fn shrink_term(term : @ast.Term) -> Iter[@ast.Term] {
  match term {
    Int(n) => if n == 0 { Iter::empty() } else { [@ast.Term::Int(0)].iter() }
    Var(_) => [@ast.Term::Int(0)].iter()
    Lam(name, body) =>
      [body].iter().concat(shrink_term(body).map(b => @ast.Term::Lam(name, b)))
    App(f, x) =>
      [f, x]
      .iter()
      .concat(shrink_term(f).map(f2 => @ast.Term::App(f2, x)))
      .concat(shrink_term(x).map(x2 => @ast.Term::App(f, x2)))
    Bop(op, l, r) =>
      [l, r]
      .iter()
      .concat(shrink_term(l).map(l2 => @ast.Term::Bop(op, l2, r)))
      .concat(shrink_term(r).map(r2 => @ast.Term::Bop(op, l, r2)))
    If(c, t, e) =>
      [c, t, e]
      .iter()
      .concat(shrink_term(c).map(c2 => @ast.Term::If(c2, t, e)))
      .concat(shrink_term(t).map(t2 => @ast.Term::If(c, t2, e)))
      .concat(shrink_term(e).map(e2 => @ast.Term::If(c, t, e2)))
    Module(defs, body) => {
      let candidates : Array[@ast.Term] = if body is Unit { [] } else { [body] }
      for i, def in defs {
        if defs.length() > 1 {
          let trimmed : Array[(@ast.VarName, @ast.Term)] = []
          for j, d in defs {
            if j != i {
              trimmed.push(d)
            }
          }
          candidates.push(
            @ast.Term::Module(ReadOnlyArray::from_array(trimmed), body),
          )
        }
        for shrunk_init in shrink_term(def.1) {
          let updated : Array[(@ast.VarName, @ast.Term)] = []
          for j, d in defs {
            if j == i {
              updated.push((d.0, shrunk_init))
            } else {
              updated.push(d)
            }
          }
          candidates.push(
            @ast.Term::Module(ReadOnlyArray::from_array(updated), body),
          )
        }
      }
      candidates
      .iter()
      .concat(shrink_term(body).map(b2 => @ast.Term::Module(defs, b2)))
    }
    Unit | LetDef(_, _) | Error(_) | Unbound(_) | Hole(_) => Iter::empty()
  }
}

///|
fn term_depth(term : @ast.Term) -> Int32 {
  match term {
    Int(_) | Var(_) | Unit | Error(_) | Unbound(_) | Hole(_) => 0
    LetDef(_, init) => 1 + term_depth(init)
    Lam(_, body) => 1 + term_depth(body)
    App(f, x) | Bop(_, f, x) => {
      let fd = term_depth(f)
      let xd = term_depth(x)
      1 + (if fd > xd { fd } else { xd })
    }
    If(c, t, e) => {
      let cd = term_depth(c)
      let td = term_depth(t)
      let ed = term_depth(e)
      let max_ct = if cd > td { cd } else { td }
      1 + (if max_ct > ed { max_ct } else { ed })
    }
    Module(defs, body) => {
      let mut max_d = term_depth(body)
      for def in defs {
        let d = term_depth(def.1)
        if d > max_d {
          max_d = d
        }
      }
      1 + max_d
    }
  }
}

///|
fn has_nested_module(term : @ast.Term, inside_module : Bool) -> Bool {
  match term {
    Module(defs, body) => {
      if inside_module {
        return true
      }
      for def in defs {
        if has_nested_module(def.1, true) {
          return true
        }
      }
      has_nested_module(body, true)
    }
    Lam(_, body) => has_nested_module(body, inside_module)
    App(f, x) | Bop(_, f, x) =>
      has_nested_module(f, inside_module) || has_nested_module(x, inside_module)
    If(c, t, e) =>
      has_nested_module(c, inside_module) ||
      has_nested_module(t, inside_module) ||
      has_nested_module(e, inside_module)
    LetDef(_, init) => has_nested_module(init, inside_module)
    Int(_) | Var(_) | Unit | Error(_) | Unbound(_) | Hole(_) => false
  }
}

///|
#derive(Debug)
priv struct RoundtripTerm(@ast.Term)

///|
impl Arbitrary for RoundtripTerm with fn arbitrary(size, rs) {
  let gen = sized(s => {
    let depth = if s <= 0 {
      0
    } else {
      let scaled = s / 15 + 1
      if scaled > 3 {
        3
      } else {
        scaled
      }
    }
    roundtrip_term_gen(depth)
  })
  RoundtripTerm(gen.run(size, rs))
}

///|
impl Shrink for RoundtripTerm with fn shrink(self) {
  shrink_term(self.0).map(t => RoundtripTerm(t))
}

///|
/// Property: parse(pretty_print(term)) == term for well-formed terms.
test "property: parse(pretty_print(term)) == term" {
  check(
    (case : RoundtripTerm) => {
      let formatted = @pretty.pretty_print(case.0)
      @lambda.parse(pretty_roundtrip_source_id(), formatted) == case.0
    },
    observe=case => {
      [
        classify(case.0 is @ast.Term::Module(_, _), "module"),
        classify(has_nested_module(case.0, false), "nested-module"),
        collect(term_depth(case.0)),
      ]
    },
    counterexample_context=case => "formatted: \{@pretty.pretty_print(case.0)}",
  )
}

///|
/// Property: parse(print_term(term)) == term — covers the SourceText (string)
/// printer, the path the layout property above does not exercise.
test "property: parse(print_term(term)) == term" {
  check(
    (case : RoundtripTerm) => {
      let formatted = @ast.print_term(case.0)
      @lambda.parse(pretty_roundtrip_source_id(), formatted) == case.0
    },
    observe=case => {
      [
        classify(case.0 is @ast.Term::Module(_, _), "module"),
        classify(has_nested_module(case.0, false), "nested-module"),
        collect(term_depth(case.0)),
      ]
    },
    counterexample_context=case => "formatted: \{@ast.print_term(case.0)}",
  )
}

///|
/// Positive control: a block-bodied lambda contains a nested Module.
/// Always-braced output must reparse to the same term.
test "roundtrip: block-bodied lambda (nested module)" {
  let term : @ast.Term = @ast.Term::Module(
    [
      (
        "f",
        @ast.Term::Lam(
          "x",
          @ast.Term::Module(
            [
              (
                "y",
                @ast.Term::Bop(
                  @ast.Bop::Plus,
                  @ast.Term::Var("x"),
                  @ast.Term::Int(1),
                ),
              ),
            ],
            @ast.Term::Var("y"),
          ),
        ),
      ),
    ],
    @ast.Term::Var("f"),
  )
  let formatted = @pretty.pretty_print(term)
  let reparsed = @lambda.parse(pretty_roundtrip_source_id(), formatted)
  inspect(reparsed == term, content="true")
}

///|
/// Regression test: binary operator RHS after a soft newline inside a `let`
/// initializer (where `allow_newline_application` is false).
test "roundtrip: binary op newline before block RHS in let" {
  let term : @ast.Term = @ast.Term::Module(
    [
      (
        "x",
        @ast.Term::Bop(
          @ast.Bop::Minus,
          @ast.Term::Int(0),
          @ast.Term::Module([("x", @ast.Term::Int(0))], @ast.Term::Int(0)),
        ),
      ),
    ],
    @ast.Term::Int(0),
  )
  let formatted = @pretty.pretty_print(term)
  let reparsed = @lambda.parse(pretty_roundtrip_source_id(), formatted)
  inspect(reparsed == term, content="true")
}

///|
/// Regression test: arrow lambda whose body is an application with a block
/// expression head must not terminate the lambda body at the closing brace.
test "roundtrip: arrow lambda with block-headed application body" {
  let term : @ast.Term = @ast.Term::Lam(
    "f",
    @ast.Term::App(
      @ast.Term::Module([("f", @ast.Term::Int(0))], @ast.Term::Int(0)),
      @ast.Term::Int(0),
    ),
  )
  let formatted = @ast.print_term(term)
  let reparsed = @lambda.parse(pretty_roundtrip_source_id(), formatted)
  inspect(reparsed == term, content="true")
}

///|
/// Regression test: formatting an application with a block argument inside a
/// `let` initializer must not insert a newline between function and argument,
/// because `parse_let_item` disables newline application.
test "roundtrip: app with block argument in let initializer" {
  let term : @ast.Term = @ast.Term::Module(
    [
      (
        "x",
        @ast.Term::App(
          @ast.Term::Var("f"),
          @ast.Term::Module([("y", @ast.Term::Int(0))], @ast.Term::Var("y")),
        ),
      ),
    ],
    @ast.Term::Var("x"),
  )
  let formatted = @pretty.pretty_print(term)
  let reparsed = @lambda.parse(pretty_roundtrip_source_id(), formatted)
  inspect(reparsed == term, content="true")
}

///|
test "empty blocks print as source that parses back" {
  for source in ["{}", "let x = {}\nx", "{ let x = 1 }", "(x) => {}", "f {}"] {
    let (term, _) = @lambda.parse_term(pretty_roundtrip_source_id(), source)
    for printed in [@ast.print_term(term), @pretty.pretty_print(term)] {
      let (again, diagnostics) = @lambda.parse_term(
        pretty_roundtrip_source_id(),
        printed,
      )
      assert_eq(diagnostics.length(), 0)
      assert_eq(again, term)
    }
  }
}

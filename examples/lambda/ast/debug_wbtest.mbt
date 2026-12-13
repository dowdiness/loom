///|
test "debug output - simple" {
  let term : Term = App(Lam("x", Var("x")), Int(42))
  inspect(
    @debug.to_string(term),
    content=(
      #|App(Lam("x", Var("x")), Int(42))
    ),
  )
}

///|
test "debug output - complex nested" {
  // let f = (x) => x + 1 in f 2
  let term : Term = Module(
    [("f", Lam("x", Bop(Plus, Var("x"), Int(1))))],
    App(Var("f"), Int(2)),
  )
  inspect(
    @debug.to_string(term),
    content=(
      #|Module(
      #|  <ReadOnlyArray: [("f", Lam("x", Bop(Plus, Var("x"), Int(1))))]>,
      #|  App(Var("f"), Int(2)),
      #|)
    ),
  )
}

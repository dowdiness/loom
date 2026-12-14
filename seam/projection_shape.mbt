///|
/// Kind of direct child element being validated by projection shape helpers.
#derive(Debug, Eq)
pub(all) enum ProjectionShapeElement {
  TokenElement
  ChildElement
}

///|
/// Cardinality expected by a projection shape helper.
#derive(Debug, Eq)
pub(all) enum ProjectionShapeExpectation {
  ExpectedZero
  ExpectedOptional
  ExpectedOne
  ExpectedAtLeastOne
}

///|
/// Structured error raised by projection shape helpers.
///
/// `message` is supplied by the projection author so language-specific error
/// text stays at the projection layer. `start` and `end` identify the source
/// range to underline: the matched direct elements when present, or the scope's
/// whole range when the expected element is missing.
#derive(Debug, Eq)
pub(all) suberror ProjectionShapeError {
  ProjectionShapeError(
    message~ : String,
    node_kind~ : RawKind,
    target_kind~ : RawKind,
    element~ : ProjectionShapeElement,
    expectation~ : ProjectionShapeExpectation,
    actual~ : Int32,
    start~ : Int32,
    end~ : Int32,
  )
}

///|
/// Internal direct-child query scope shared by `SyntaxNode` and `ElementGroup`.
priv trait ProjectionScope {
  fn scope_node_kind(Self) -> RawKind
  fn scope_span(Self) -> (Int32, Int32)
  fn scope_tokens_of_kind(Self, RawKind) -> Iter[SyntaxToken]
  fn scope_children_of_kind(Self, RawKind) -> Iter[SyntaxNode]
}

///|
priv enum CardinalityScan[T] {
  Empty
  One(T)
  Many(count~ : Int32, start~ : Int32, end~ : Int32)
}

///|
/// Single-pass zero-allocation cardinality scan over a lazy iterator.
fn[T] scan_cardinality(
  iter : Iter[T],
  start_of : (T) -> Int32,
  end_of : (T) -> Int32,
) -> CardinalityScan[T] {
  let mut first : T? = None
  let mut count = 0
  let mut first_start = 0
  let mut last_end = 0
  for item in iter {
    if count == 0 {
      first = Some(item)
      first_start = start_of(item)
    }
    last_end = end_of(item)
    count += 1
  }
  match first {
    None => Empty
    Some(item) if count == 1 => One(item)
    Some(_) => Many(count~, start=first_start, end=last_end)
  }
}

///|
fn[S : ProjectionScope] scope_shape_error(
  scope : S,
  target_kind : RawKind,
  element : ProjectionShapeElement,
  expectation : ProjectionShapeExpectation,
  actual : Int32,
  first_start : Int32,
  last_end : Int32,
  message~ : String,
) -> ProjectionShapeError {
  let (start, end) = if actual == 0 {
    scope.scope_span()
  } else {
    (first_start, last_end)
  }
  ProjectionShapeError(
    message~,
    node_kind=scope.scope_node_kind(),
    target_kind~,
    element~,
    expectation~,
    actual~,
    start~,
    end~,
  )
}

///|
fn[S : ProjectionScope] scope_expect_no_tokens(
  scope : S,
  kind : RawKind,
  message~ : String,
) -> Unit raise ProjectionShapeError {
  match
    scan_cardinality(scope.scope_tokens_of_kind(kind), tok => tok.start(), tok => {
      tok.end()
    }) {
    Empty => ()
    One(tok) =>
      raise scope_shape_error(
        scope,
        kind,
        TokenElement,
        ExpectedZero,
        1,
        tok.start(),
        tok.end(),
        message~,
      )
    Many(count~, start~, end~) =>
      raise scope_shape_error(
        scope,
        kind,
        TokenElement,
        ExpectedZero,
        count,
        start,
        end,
        message~,
      )
  }
}

///|
fn[S : ProjectionScope] scope_optional_token(
  scope : S,
  kind : RawKind,
  message~ : String,
) -> SyntaxToken? raise ProjectionShapeError {
  match
    scan_cardinality(scope.scope_tokens_of_kind(kind), tok => tok.start(), tok => {
      tok.end()
    }) {
    Empty => None
    One(tok) => Some(tok)
    Many(count~, start~, end~) =>
      raise scope_shape_error(
        scope,
        kind,
        TokenElement,
        ExpectedOptional,
        count,
        start,
        end,
        message~,
      )
  }
}

///|
fn[S : ProjectionScope] scope_required_token(
  scope : S,
  kind : RawKind,
  message~ : String,
) -> SyntaxToken raise ProjectionShapeError {
  match
    scan_cardinality(scope.scope_tokens_of_kind(kind), tok => tok.start(), tok => {
      tok.end()
    }) {
    One(tok) => tok
    Empty =>
      raise scope_shape_error(
        scope,
        kind,
        TokenElement,
        ExpectedOne,
        0,
        0,
        0,
        message~,
      )
    Many(count~, start~, end~) =>
      raise scope_shape_error(
        scope,
        kind,
        TokenElement,
        ExpectedOne,
        count,
        start,
        end,
        message~,
      )
  }
}

///|
fn[S : ProjectionScope] scope_required_tokens(
  scope : S,
  kind : RawKind,
  message~ : String,
) -> Array[SyntaxToken] raise ProjectionShapeError {
  let matches = scope.scope_tokens_of_kind(kind).to_array()
  if matches.length() > 0 {
    matches
  } else {
    raise scope_shape_error(
      scope,
      kind,
      TokenElement,
      ExpectedAtLeastOne,
      0,
      0,
      0,
      message~,
    )
  }
}

///|
fn[S : ProjectionScope] scope_expect_no_children(
  scope : S,
  kind : RawKind,
  message~ : String,
) -> Unit raise ProjectionShapeError {
  match
    scan_cardinality(
      scope.scope_children_of_kind(kind),
      child => child.start(),
      child => child.end(),
    ) {
    Empty => ()
    One(child) =>
      raise scope_shape_error(
        scope,
        kind,
        ChildElement,
        ExpectedZero,
        1,
        child.start(),
        child.end(),
        message~,
      )
    Many(count~, start~, end~) =>
      raise scope_shape_error(
        scope,
        kind,
        ChildElement,
        ExpectedZero,
        count,
        start,
        end,
        message~,
      )
  }
}

///|
fn[S : ProjectionScope] scope_optional_child(
  scope : S,
  kind : RawKind,
  message~ : String,
) -> SyntaxNode? raise ProjectionShapeError {
  match
    scan_cardinality(
      scope.scope_children_of_kind(kind),
      child => child.start(),
      child => child.end(),
    ) {
    Empty => None
    One(child) => Some(child)
    Many(count~, start~, end~) =>
      raise scope_shape_error(
        scope,
        kind,
        ChildElement,
        ExpectedOptional,
        count,
        start,
        end,
        message~,
      )
  }
}

///|
fn[S : ProjectionScope] scope_required_child(
  scope : S,
  kind : RawKind,
  message~ : String,
) -> SyntaxNode raise ProjectionShapeError {
  match
    scan_cardinality(
      scope.scope_children_of_kind(kind),
      child => child.start(),
      child => child.end(),
    ) {
    One(child) => child
    Empty =>
      raise scope_shape_error(
        scope,
        kind,
        ChildElement,
        ExpectedOne,
        0,
        0,
        0,
        message~,
      )
    Many(count~, start~, end~) =>
      raise scope_shape_error(
        scope,
        kind,
        ChildElement,
        ExpectedOne,
        count,
        start,
        end,
        message~,
      )
  }
}

///|
fn[S : ProjectionScope] scope_required_children(
  scope : S,
  kind : RawKind,
  message~ : String,
) -> Array[SyntaxNode] raise ProjectionShapeError {
  let matches = scope.scope_children_of_kind(kind).to_array()
  if matches.length() > 0 {
    matches
  } else {
    raise scope_shape_error(
      scope,
      kind,
      ChildElement,
      ExpectedAtLeastOne,
      0,
      0,
      0,
      message~,
    )
  }
}

///|
impl ProjectionScope for SyntaxNode with fn scope_node_kind(self) {
  self.kind()
}

///|
impl ProjectionScope for SyntaxNode with fn scope_span(self) {
  (self.start(), self.end())
}

///|
impl ProjectionScope for SyntaxNode with fn scope_tokens_of_kind(self, kind) {
  self.tokens_of_kind(kind)
}

///|
impl ProjectionScope for SyntaxNode with fn scope_children_of_kind(self, kind) {
  self.children_of_kind(kind)
}

///|
/// Require zero direct tokens of `kind`.
pub fn[K : ToRawKind] SyntaxNode::expect_no_tokens_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> Unit raise ProjectionShapeError {
  scope_expect_no_tokens(self, kind.to_raw(), message~)
}

///|
/// Accept zero or one direct token of `kind`; reject two or more.
pub fn[K : ToRawKind] SyntaxNode::optional_token_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> SyntaxToken? raise ProjectionShapeError {
  scope_optional_token(self, kind.to_raw(), message~)
}

///|
/// Require exactly one direct token of `kind`.
pub fn[K : ToRawKind] SyntaxNode::required_token_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> SyntaxToken raise ProjectionShapeError {
  scope_required_token(self, kind.to_raw(), message~)
}

///|
/// Require at least one direct token of `kind`, preserving source order.
pub fn[K : ToRawKind] SyntaxNode::required_tokens_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> Array[SyntaxToken] raise ProjectionShapeError {
  scope_required_tokens(self, kind.to_raw(), message~)
}

///|
/// Require zero direct child nodes of `kind`.
pub fn[K : ToRawKind] SyntaxNode::expect_no_children_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> Unit raise ProjectionShapeError {
  scope_expect_no_children(self, kind.to_raw(), message~)
}

///|
/// Accept zero or one direct child node of `kind`; reject two or more.
pub fn[K : ToRawKind] SyntaxNode::optional_child_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> SyntaxNode? raise ProjectionShapeError {
  scope_optional_child(self, kind.to_raw(), message~)
}

///|
/// Require exactly one direct child node of `kind`.
pub fn[K : ToRawKind] SyntaxNode::required_child_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> SyntaxNode raise ProjectionShapeError {
  scope_required_child(self, kind.to_raw(), message~)
}

///|
/// Require at least one direct child node of `kind`, preserving source order.
pub fn[K : ToRawKind] SyntaxNode::required_children_of_kind(
  self : SyntaxNode,
  kind : K,
  message~ : String,
) -> Array[SyntaxNode] raise ProjectionShapeError {
  scope_required_children(self, kind.to_raw(), message~)
}

///|
pub extend ProjectionShapeElement with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ProjectionShapeElement with Eq::{not_equal, equal}

///|
pub extend ProjectionShapeExpectation with @moonbitlang/core/debug.Debug::{
  to_repr,
}

///|
pub extend ProjectionShapeExpectation with Eq::{not_equal, equal}

///|
pub extend ProjectionShapeError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ProjectionShapeError with Eq::{not_equal, equal}

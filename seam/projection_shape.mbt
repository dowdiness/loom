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
/// Direct-child query scope shared by `SyntaxNode` and `ElementGroup`.
///
/// Implementors provide only the parent node, fallback span, and lazy direct
/// token/child iterators; all cardinality validators are supplied as zero-copy
/// default implementations.
pub(open) trait ProjectionScope {
  fn scope_node(Self) -> SyntaxNode
  fn scope_span(Self) -> (Int32, Int32)
  fn scope_tokens_of_kind(Self, RawKind) -> Iter[SyntaxToken]
  fn scope_children_of_kind(Self, RawKind) -> Iter[SyntaxNode]
  fn expect_no_tokens_of_kind(Self, RawKind, message~ : String) -> Unit raise ProjectionShapeError = _
  fn optional_token_of_kind(Self, RawKind, message~ : String) -> SyntaxToken? raise ProjectionShapeError = _
  fn required_token_of_kind(Self, RawKind, message~ : String) -> SyntaxToken raise ProjectionShapeError = _
  fn required_tokens_of_kind(Self, RawKind, message~ : String) -> Array[
    SyntaxToken,
  ] raise ProjectionShapeError = _
  fn expect_no_children_of_kind(Self, RawKind, message~ : String) -> Unit raise ProjectionShapeError = _
  fn optional_child_of_kind(Self, RawKind, message~ : String) -> SyntaxNode? raise ProjectionShapeError = _
  fn required_child_of_kind(Self, RawKind, message~ : String) -> SyntaxNode raise ProjectionShapeError = _
  fn required_children_of_kind(Self, RawKind, message~ : String) -> Array[
    SyntaxNode,
  ] raise ProjectionShapeError = _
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
    node_kind=scope.scope_node().kind(),
    target_kind~,
    element~,
    expectation~,
    actual~,
    start~,
    end~,
  )
}

///|
/// Require zero direct tokens of `kind`.
impl ProjectionScope with fn expect_no_tokens_of_kind(self, kind, message~) {
  let mut count = 0
  let mut first_start = 0
  let mut last_end = 0
  for tok in self.scope_tokens_of_kind(kind) {
    if count == 0 {
      first_start = tok.start()
    }
    last_end = tok.end()
    count += 1
  }
  if count != 0 {
    raise scope_shape_error(
      self,
      kind,
      TokenElement,
      ExpectedZero,
      count,
      first_start,
      last_end,
      message~,
    )
  }
}

///|
/// Accept zero or one direct token of `kind`; reject two or more.
impl ProjectionScope with fn optional_token_of_kind(self, kind, message~) {
  let mut first : SyntaxToken? = None
  let mut count = 0
  let mut first_start = 0
  let mut last_end = 0
  for tok in self.scope_tokens_of_kind(kind) {
    if count == 0 {
      first = Some(tok)
      first_start = tok.start()
    }
    last_end = tok.end()
    count += 1
  }
  if count <= 1 {
    first
  } else {
    raise scope_shape_error(
      self,
      kind,
      TokenElement,
      ExpectedOptional,
      count,
      first_start,
      last_end,
      message~,
    )
  }
}

///|
/// Require exactly one direct token of `kind`.
impl ProjectionScope with fn required_token_of_kind(self, kind, message~) {
  let mut first : SyntaxToken? = None
  let mut count = 0
  let mut first_start = 0
  let mut last_end = 0
  for tok in self.scope_tokens_of_kind(kind) {
    if count == 0 {
      first = Some(tok)
      first_start = tok.start()
    }
    last_end = tok.end()
    count += 1
  }
  match first {
    Some(tok) if count == 1 => tok
    _ =>
      raise scope_shape_error(
        self,
        kind,
        TokenElement,
        ExpectedOne,
        count,
        first_start,
        last_end,
        message~,
      )
  }
}

///|
/// Require at least one direct token of `kind`, preserving source order.
impl ProjectionScope with fn required_tokens_of_kind(self, kind, message~) {
  let matches = self.scope_tokens_of_kind(kind).to_array()
  if matches.length() > 0 {
    matches
  } else {
    raise scope_shape_error(
      self,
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
/// Require zero direct child nodes of `kind`.
impl ProjectionScope with fn expect_no_children_of_kind(self, kind, message~) {
  let mut count = 0
  let mut first_start = 0
  let mut last_end = 0
  for child in self.scope_children_of_kind(kind) {
    if count == 0 {
      first_start = child.start()
    }
    last_end = child.end()
    count += 1
  }
  if count != 0 {
    raise scope_shape_error(
      self,
      kind,
      ChildElement,
      ExpectedZero,
      count,
      first_start,
      last_end,
      message~,
    )
  }
}

///|
/// Accept zero or one direct child node of `kind`; reject two or more.
impl ProjectionScope with fn optional_child_of_kind(self, kind, message~) {
  let mut first : SyntaxNode? = None
  let mut count = 0
  let mut first_start = 0
  let mut last_end = 0
  for child in self.scope_children_of_kind(kind) {
    if count == 0 {
      first = Some(child)
      first_start = child.start()
    }
    last_end = child.end()
    count += 1
  }
  if count <= 1 {
    first
  } else {
    raise scope_shape_error(
      self,
      kind,
      ChildElement,
      ExpectedOptional,
      count,
      first_start,
      last_end,
      message~,
    )
  }
}

///|
/// Require exactly one direct child node of `kind`.
impl ProjectionScope with fn required_child_of_kind(self, kind, message~) {
  let mut first : SyntaxNode? = None
  let mut count = 0
  let mut first_start = 0
  let mut last_end = 0
  for child in self.scope_children_of_kind(kind) {
    if count == 0 {
      first = Some(child)
      first_start = child.start()
    }
    last_end = child.end()
    count += 1
  }
  match first {
    Some(child) if count == 1 => child
    _ =>
      raise scope_shape_error(
        self,
        kind,
        ChildElement,
        ExpectedOne,
        count,
        first_start,
        last_end,
        message~,
      )
  }
}

///|
/// Require at least one direct child node of `kind`, preserving source order.
impl ProjectionScope with fn required_children_of_kind(self, kind, message~) {
  let matches = self.scope_children_of_kind(kind).to_array()
  if matches.length() > 0 {
    matches
  } else {
    raise scope_shape_error(
      self,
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
pub impl ProjectionScope for SyntaxNode with fn scope_node(self) {
  self
}

///|
pub impl ProjectionScope for SyntaxNode with fn scope_span(self) {
  (self.start(), self.end())
}

///|
pub impl ProjectionScope for SyntaxNode with fn scope_tokens_of_kind(self, kind) {
  self.tokens_of_kind(kind)
}

///|
pub impl ProjectionScope for SyntaxNode with fn scope_children_of_kind(
  self,
  kind,
) {
  self.children_of_kind(kind)
}

///|
pub extend SyntaxNode with ProjectionScope::{
  expect_no_tokens_of_kind,
  optional_token_of_kind,
  required_token_of_kind,
  required_tokens_of_kind,
  expect_no_children_of_kind,
  optional_child_of_kind,
  required_child_of_kind,
  required_children_of_kind,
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

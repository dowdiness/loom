///|
/// JSON editor-facing syntax roles.
///
/// These roles are intentionally local to the JSON example. They describe CST
/// token roles for highlighting/projection, not JSON domain graph roles.
#derive(Eq, Debug)
pub(all) enum JsonRole {
  PropertyKey
  StringValue
  NumberLiteral
  BooleanLiteral
  NullLiteral
  Punctuation
  Error
}

///|
/// Stable lower-kebab role name used by editor-neutral exports.
pub fn JsonRole::export_name(self : JsonRole) -> String {
  match self {
    PropertyKey => "property-key"
    StringValue => "string-value"
    NumberLiteral => "number-literal"
    BooleanLiteral => "boolean-literal"
    NullLiteral => "null-literal"
    Punctuation => "punctuation"
    Error => "error"
  }
}

///|
/// A role assigned to a UTF-16 source span.
#derive(Eq, Debug)
pub struct JsonRoleSpan {
  priv role : JsonRole
  priv start : Int32
  priv end : Int32
}

///|
pub fn JsonRoleSpan::JsonRoleSpan(
  role~ : JsonRole,
  start~ : Int32,
  end~ : Int32,
) -> JsonRoleSpan {
  { role, start, end, }
}

///|
pub fn JsonRoleSpan::role(self : JsonRoleSpan) -> JsonRole {
  self.role
}

///|
pub fn JsonRoleSpan::start(self : JsonRoleSpan) -> Int32 {
  self.start
}

///|
pub fn JsonRoleSpan::end(self : JsonRoleSpan) -> Int32 {
  self.end
}

///|
/// Convert this typed role span to the stable editor-neutral export shape.
fn JsonRoleSpan::to_export(self : JsonRoleSpan) -> JsonRoleSpanExport {
  JsonRoleSpanExport(
    start=self.start(),
    end=self.end(),
    role=self.role().export_name(),
  )
}

///|
/// Editor-neutral JSON/JS-facing role span.
///
/// `start` and `end` are UTF-16 source offsets. `role` is one of the stable
/// lower-kebab names returned by `JsonRole::export_name`.
#derive(Eq, Debug)
pub struct JsonRoleSpanExport {
  priv start : Int32
  priv end : Int32
  priv role : String
}

///|
fn JsonRoleSpanExport::JsonRoleSpanExport(
  start~ : Int32,
  end~ : Int32,
  role~ : String,
) -> JsonRoleSpanExport {
  { start, end, role, }
}

///|
pub fn JsonRoleSpanExport::start(self : JsonRoleSpanExport) -> Int32 {
  self.start
}

///|
pub fn JsonRoleSpanExport::end(self : JsonRoleSpanExport) -> Int32 {
  self.end
}

///|
pub fn JsonRoleSpanExport::role(self : JsonRoleSpanExport) -> String {
  self.role
}

///|
pub impl ToJson for JsonRoleSpanExport with fn to_json(self) -> Json {
  {
    "start": (self.start : Int32),
    "end": (self.end : Int32),
    "role": self.role,
  }
}

///|
/// Convert typed JSON role spans to the editor-neutral export shape.
pub fn export_roles(
  spans : ArrayView[JsonRoleSpan],
) -> Array[JsonRoleSpanExport] {
  spans.iter().map(span => span.to_export()).to_array()
}

///|
fn json_token_role(
  parent_kind : SyntaxKind,
  token_kind : SyntaxKind,
) -> JsonRole? {
  match (parent_kind, token_kind) {
    (_, WhitespaceToken | EofToken) => None
    (_, ErrorToken) | (ErrorNode, _) => Some(Error)
    (MemberNode, StringToken) => Some(PropertyKey)
    (
      _,
      LBraceToken
      | RBraceToken
      | LBracketToken
      | RBracketToken
      | ColonToken
      | CommaToken,
    ) => Some(Punctuation)
    (_, StringToken) => Some(StringValue)
    (_, NumberToken) => Some(NumberLiteral)
    (_, TrueKeyword | FalseKeyword) => Some(BooleanLiteral)
    (_, NullKeyword) => Some(NullLiteral)
    _ => None
  }
}

///|
fn json_role_spans_iter(node : @seam.SyntaxNode) -> Iter[JsonRoleSpan] {
  let parent_kind = SyntaxKind::from_raw(node.kind())
  node
  .elements()
  .flat_map(element => {
    match element {
      Node(child) => json_role_spans_iter(child)
      Token(token) =>
        match json_token_role(parent_kind, SyntaxKind::from_raw(token.kind())) {
          Some(role) =>
            Iter::singleton(
              JsonRoleSpan(role~, start=token.start(), end=token.end()),
            )
          None => Iter::empty()
        }
    }
  })
}

///|
/// Project a JSON syntax tree to ordered editor role spans.
///
/// Whitespace and EOF are intentionally omitted. String tokens that are direct
/// children of `MemberNode` become `PropertyKey`; string tokens elsewhere become
/// `StringValue`.
pub fn roles(
  syntax : @seam.SyntaxNode,
) -> ReadOnlyArray[JsonRoleSpan] {
  ReadOnlyArray::from_iter(json_role_spans_iter(syntax))
}

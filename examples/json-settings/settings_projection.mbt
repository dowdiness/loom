// settings_projection.mbt — pure CST → raw-settings projection.
//
// Walks a `@seam.SyntaxNode` produced by `@json.json_grammar` and enforces the
// three settings rules the grammar cannot: root is an object, every value is a
// number, no duplicate keys. The projection is a pure function of the CST — it
// never touches the identity tracker or the last-good document.
//
// The rules are expressed as composed `required_*_of_kind` calls raising
// `@seam.CardinalityError` (see seam/pkg.generated.mbti), rather
// than hand-rolled match-on-kind shape checking. Each shape error's `message`
// becomes one projection diagnostic.

///|
/// One projected entry before identity allocation. Carries the decoded key, the
/// decoded numeric value, and the UTF-16 offsets of the key token (used to build
/// a `@loom.ProjectionLeaf` for stable-identity realignment).
priv struct RawSetting {
  key : String
  value : Double
  key_start : Int32
  key_end : Int32
}

///|
/// Project a settings document from a recovered syntax tree.
///
/// Returns `Ok(raws)` in document order when all three rules hold, or
/// `Err(messages)` with one message per violated rule.
fn project_settings(
  root : @seam.SyntaxNode,
) -> Result[Array[RawSetting], Array[String]] {
  // Rule 1: the document root must contain a single JSON object.
  let object = root
    .query_children(@json.SyntaxKind::ObjectNode)
    .expect_one(message="settings document root must be a JSON object") catch {
      @seam.CardinalityError(message~, ..) => return Err([message])
    }
  let raws : Array[RawSetting] = []
  let errors : Array[String] = []
  let seen : Map[String, Bool] = Map([])
  for member_node in object.children_of(@json.SyntaxKind::MemberNode) {
    let key_token = member_node
      .query_tokens(@json.SyntaxKind::StringToken)
      .expect_one(message="settings member must have a string key") catch {
        @seam.CardinalityError(message~, ..) => {
          errors.push(message)
          continue
        }
      }
    let key = @json.parse_json_string(key_token.text())
    // Rule 2: a member's value must be a JSON number.
    let number_token = try {
      let number_value = member_node
        .query_children(@json.SyntaxKind::NumberValue)
        .expect_one(message="value of '" + key + "' must be a number")
      number_value
      .query_tokens(@json.SyntaxKind::NumberToken)
      .expect_one(message="value of '" + key + "' must be a number literal")
    } catch {
      @seam.CardinalityError(message~, ..) => {
        errors.push(message)
        continue
      }
    }
    let value = @string.parse_double(number_token.text()) catch {
      _ => {
        errors.push(
          "value of '" +
          key +
          "' is not a valid number: " +
          number_token.text().to_owned(),
        )
        continue
      }
    }
    // Rule 3: keys must be unique within the document.
    if seen.contains(key) {
      errors.push("duplicate settings key: '" + key + "'")
      continue
    }
    seen[key] = true
    raws.push({
      key,
      value,
      key_start: key_token.start(),
      key_end: key_token.end(),
    })
  }
  if errors.length() > 0 {
    Err(errors)
  } else {
    Ok(raws)
  }
}

///|
/// Build an identity leaf from a raw setting: the key token's UTF-16 span plus
/// the decoded key as the domain equality key.
fn RawSetting::to_leaf(raw : RawSetting) -> @projection.LeafSpan[String] {
  @projection.LeafSpan(
    range=try! @diagnostic.TextRange::from_offsets(raw.key_start, raw.key_end),
    key=raw.key,
  )
}

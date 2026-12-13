// JSX AST — the CstFold target for Phase 2's projection pipeline.
//
// Divergences from the plan's starting-point shape, decided at Step 5
// (recorded in canopy docs/plans/2026-07-09-jsx-incremental-parser-
// generative-ui.md Task 1.2):
// - Root(children): a streaming prefix legally has several roots
//   ("<div/>text"); json's single-child root fold does not fit, and
//   reusing Fragment would conflate `<>...</>` with the document root.
// - JsxAttrValue::Bare: boolean attributes (`<div hidden/>`) and
//   EOF-truncated `<div cla` both produce value-less AttrNodes.
// - StringLit stores unquoted content; diagnostics, not the AST, carry
//   the unterminated-literal fact (Design B case 3).

///|
#derive(Eq, Debug)
pub(all) enum JsxNode {
  Root(children~ : ReadOnlyArray[JsxNode])
  Element(
    tag~ : String,
    attrs~ : ReadOnlyArray[JsxAttr],
    children~ : ReadOnlyArray[JsxNode],
  )
  Fragment(children~ : ReadOnlyArray[JsxNode])
  Text(String)
  // opaque {...} content, unparsed; string-literal chunks keep their
  // quote characters — they are expression source text
  ExprSpan(raw~ : String)
  Error(String)
}

///|
/// Fields are readable cross-package (`pub` closes construction only);
/// construct via the JsxAttr::JsxAttr constructor.
#derive(Eq, Debug)
pub struct JsxAttr {
  name : String
  value : JsxAttrValue
}

///|
pub fn JsxAttr::JsxAttr(name~ : String, value~ : JsxAttrValue) -> JsxAttr {
  { name, value, }
}

///|
#derive(Eq, Debug)
pub(all) enum JsxAttrValue {
  StringLit(String)
  ExprSpan(raw~ : String)
  Bare
}

///|
pub extend JsxAttr with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend JsxAttr with Eq::{equal, not_equal}

///|
pub extend JsxAttrValue with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend JsxAttrValue with Eq::{equal, not_equal}

///|
pub extend JsxNode with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend JsxNode with Eq::{equal, not_equal}

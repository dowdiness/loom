import { foldInside, foldNodeProp } from "@codemirror/language";
import { styleTags, tags as t } from "@lezer/highlight";
import { createLoomLanguage } from "@dowdiness/loom-codemirror";
import * as jsonFfi from "../dist/codemirror-json.mjs";

/**
 * CodeMirror 6 highlight tags and fold rules for Loom's `grammars/json`.
 */
export const jsonNodeProps = [
  styleTags({
    "MemberNode/StringToken": t.propertyName,
    "StringValue/StringToken": t.string,
    StringToken: t.string,
    NumberToken: t.number,
    "TrueKeyword FalseKeyword": t.bool,
    NullKeyword: t.null,
    "LBraceToken RBraceToken": t.brace,
    "LBracketToken RBracketToken": t.squareBracket,
    "ColonToken CommaToken": t.punctuation,
  }),
  foldNodeProp.add({
    ObjectNode: foldInside,
    ArrayNode: foldInside,
  }),
];

/**
 * Create a `LoomSession` backed by the compiled MoonBit `examples/codemirror-json`
 * JS foreign library.
 *
 * Optionally accepts an `onReuseCount` observer for incremental reuse tests
 * and benchmarks.
 */
export function createJsonLoomSession(initialSource, options = {}) {
  const session = jsonFfi.create_session(initialSource);
  return {
    applyEdits(starts, ends, texts) {
      const reused = jsonFfi.apply_edits(session, starts, ends, texts);
      options.onReuseCount?.(reused);
    },
    replaceSource(source) {
      jsonFfi.replace_source(session, source);
    },
    exportTree() {
      const buffer = jsonFfi.export_tree(session);
      return {
        topId: jsonFfi.tree_top_id(session),
        length: jsonFfi.tree_length(session),
        buffer,
      };
    },
    diagnosticsJson() {
      return jsonFfi.diagnostics_json(session);
    },
  };
}

/**
 * Create a complete CodeMirror 6 `LoomLanguageHandle` for Loom's JSON grammar.
 */
export function createJsonLoomLanguage(options = {}) {
  return createLoomLanguage({
    name: "json",
    specJson: jsonFfi.spec_json(),
    createSession: (initialSource) => createJsonLoomSession(initialSource, options),
    props: jsonNodeProps,
    languageData: {
      closeBrackets: { brackets: ["[", "{", '"'] },
    },
    extensions: options.extensions,
  });
}

export { jsonFfi };

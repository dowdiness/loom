import assert from "node:assert/strict";
import test from "node:test";
import {
  Language,
  LanguageSupport,
  defineLanguageFacet,
  foldable,
  matchBrackets,
  syntaxTree,
  syntaxTreeAvailable,
} from "@codemirror/language";
import { forEachDiagnostic, setDiagnostics } from "@codemirror/lint";
import { Compartment, EditorState, Text } from "@codemirror/state";
import {
  NodeSet,
  NodeType,
  Parser,
  Tree,
  parseMixed,
} from "@lezer/common";
import { classHighlighter, highlightTree } from "@lezer/highlight";
import {
  FlatTreeCursor,
  LoomBridgeError,
  LoomLezerParser,
  buildNodeSet,
  buildTreeFromFlatSlice,
  createLoomLinter,
  mapDiagnosticsToCM6,
  validateSpec,
} from "@dowdiness/loom-codemirror";
import {
  createJsonLoomLanguage,
  createJsonLoomSession,
  jsonFfi,
} from "./json_language.mjs";

function collectAncestors(tree, pos, side = -1) {
  const names = [];
  let node = tree.resolveInner(pos, side);
  while (node) {
    names.push(node.name);
    node = node.parent;
  }
  return names;
}

function hasErrorNode(tree) {
  let found = false;
  tree.iterate({
    enter(node) {
      if (node.type.isError) {
        found = true;
        return false;
      }
    },
  });
  return found;
}

test("initial parse builds full Lezer syntaxTree with exact UTF-16 spans", () => {
  const jsonLang = createJsonLoomLanguage();
  const doc = '{"a": [1, true, null, "hi"]}';
  const state = EditorState.create({ doc, extensions: [jsonLang.support] });

  const tree = syntaxTree(state);
  assert.equal(tree.type.name, "RootNode");
  assert.equal(tree.length, doc.length);
  assert.equal(syntaxTreeAvailable(state), true);
  assert.deepEqual(jsonLang.diagnostics(state), []);

  const keyPos = doc.indexOf('"a"') + 1;
  assert.deepEqual(collectAncestors(tree, keyPos, 1), [
    "StringToken",
    "MemberNode",
    "ObjectNode",
    "RootNode",
  ]);
});

test("incremental edits reuse CST nodes and support multi-cursor edits", () => {
  const reuseCounts = [];
  const jsonLang = createJsonLoomLanguage({
    onReuseCount: (n) => reuseCounts.push(n),
  });

  const entries = [];
  for (let i = 0; i < 100; i++) {
    entries.push(`"member_${String(i).padStart(3, "0")}": ${i % 2 === 0 ? "true" : "false"}`);
  }
  const initialDoc = `{${entries.join(", ")}}`;
  let state = EditorState.create({ doc: initialDoc, extensions: [jsonLang.support] });

  // Single-point edit in the middle
  const midIdx = initialDoc.indexOf('"member_040": true') + 14;
  state = state.update({
    changes: { from: midIdx, to: midIdx + 4, insert: "false" },
  }).state;

  assert.equal(syntaxTree(state).length, state.doc.length);
  assert.deepEqual(jsonLang.diagnostics(state), []);
  assert.ok(reuseCounts.length === 1 && reuseCounts[0] > 0, `expected reuse > 0, got ${reuseCounts}`);

  // Multi-cursor simultaneous edit
  const firstIdx = state.doc.toString().indexOf('"member_000": true') + 14;
  const lastIdx = state.doc.toString().indexOf('"member_078": true') + 14;
  state = state.update({
    changes: [
      { from: firstIdx, to: firstIdx + 4, insert: "false" },
      { from: lastIdx, to: lastIdx + 4, insert: "false" },
    ],
  }).state;

  assert.equal(syntaxTree(state).length, state.doc.length);
  assert.deepEqual(jsonLang.diagnostics(state), []);
});

test("incremental lexer lookahead edits (tru -> true, 1e+ -> 1e+2) recover cleanly", () => {
  const jsonLang = createJsonLoomLanguage();

  // tru -> true
  let s1 = EditorState.create({ doc: "tru", extensions: [jsonLang.support] });
  assert.ok(jsonLang.diagnostics(s1).length > 0);
  s1 = s1.update({ changes: { from: 3, to: 3, insert: "e" } }).state;
  assert.equal(s1.doc.toString(), "true");
  assert.equal(syntaxTree(s1).length, 4);
  assert.deepEqual(jsonLang.diagnostics(s1), []);

  // 1e+ -> 1e+2
  let s2 = EditorState.create({ doc: "1e+", extensions: [jsonLang.support] });
  assert.ok(jsonLang.diagnostics(s2).length > 0);
  s2 = s2.update({ changes: { from: 3, to: 3, insert: "2" } }).state;
  assert.equal(s2.doc.toString(), "1e+2");
  assert.equal(syntaxTree(s2).length, 4);
  assert.deepEqual(jsonLang.diagnostics(s2), []);
});

test("EditorState branching, Undo, and Compartment reconfigure stay strictly consistent", () => {
  const jsonLang = createJsonLoomLanguage();
  const compartment = new Compartment();
  const baseDoc = '{"x": 1}';
  const s0 = EditorState.create({
    doc: baseDoc,
    extensions: [compartment.of(jsonLang.support)],
  });

  // Branch A: valid edit
  const trA = s0.update({ changes: { from: 6, to: 7, insert: "42" } });
  const sA = trA.state;
  // Branch B from the SAME base state s0: invalid edit
  const sB = s0.update({ changes: { from: 6, to: 7, insert: "@" } }).state;

  assert.equal(syntaxTree(sA).length, sA.doc.length);
  assert.deepEqual(jsonLang.diagnostics(sA), []);

  assert.equal(syntaxTree(sB).length, sB.doc.length);
  assert.ok(jsonLang.diagnostics(sB).length > 0);
  // Diagnostics on s0 and sA remain uncorrupted after branching sB
  assert.deepEqual(jsonLang.diagnostics(s0), []);
  assert.deepEqual(jsonLang.diagnostics(sA), []);

  // Undo via inverted changes
  const sUndo = sA.update({ changes: trA.changes.invert(s0.doc) }).state;
  assert.equal(sUndo.doc.toString(), baseDoc);
  assert.equal(syntaxTree(sUndo).length, baseDoc.length);
  assert.deepEqual(jsonLang.diagnostics(sUndo), []);

  // Compartment detach & reattach
  const sDetached = sA.update({ effects: compartment.reconfigure([]) }).state;
  assert.equal(syntaxTree(sDetached).length, 0);
  const sReattached = sDetached.update({
    effects: compartment.reconfigure(jsonLang.support),
  }).state;
  assert.equal(syntaxTree(sReattached).type.name, "RootNode");
  assert.equal(syntaxTree(sReattached).length, sReattached.doc.length);
});

test("multi-instance isolation: two EditorStates share one LanguageSupport without cross-talk", () => {
  const jsonLang = createJsonLoomLanguage();
  let stateA = EditorState.create({ doc: '{"a": 1}', extensions: [jsonLang.support] });
  let stateB = EditorState.create({ doc: '{"b": [1, 2]}', extensions: [jsonLang.support] });

  stateA = stateA.update({ changes: { from: 6, to: 7, insert: "@" } }).state;
  stateB = stateB.update({ changes: { from: 11, to: 11, insert: ", 3" } }).state;

  assert.equal(syntaxTree(stateA).length, stateA.doc.length);
  assert.ok(jsonLang.diagnostics(stateA).length > 0);

  assert.equal(syntaxTree(stateB).length, stateB.doc.length);
  assert.deepEqual(jsonLang.diagnostics(stateB), []);
});

test("syntaxHighlighting distinguishes propertyName from string value", () => {
  const jsonLang = createJsonLoomLanguage();
  const doc = '{"key": "val", "n": 42, "ok": true}';
  const state = EditorState.create({ doc, extensions: [jsonLang.support] });
  const spans = [];
  highlightTree(syntaxTree(state), classHighlighter, (from, to, classes) => {
    spans.push({ text: doc.slice(from, to), classes });
  });

  const keySpan = spans.find((s) => s.text === '"key"');
  const valSpan = spans.find((s) => s.text === '"val"');
  const numSpan = spans.find((s) => s.text === "42");
  const boolSpan = spans.find((s) => s.text === "true");

  assert.ok(keySpan, "expected highlight span for property key");
  assert.ok(valSpan, "expected highlight span for string value");
  assert.notEqual(keySpan.classes, valSpan.classes, "propertyName and string should differ");
  assert.ok(numSpan, "expected highlight span for number");
  assert.ok(boolSpan, "expected highlight span for boolean");
});

test("bracketMatching and foldable work via TreeExportSpec metadata", () => {
  const jsonLang = createJsonLoomLanguage();
  const doc = '{\n  "arr": [\n    1,\n    2\n  ]\n}';
  const state = EditorState.create({ doc, extensions: [jsonLang.support] });

  const braceMatch = matchBrackets(state, 0, 1);
  assert.ok(braceMatch && braceMatch.matched);
  assert.equal(braceMatch.start.from, 0);
  assert.equal(braceMatch.end?.from, doc.length - 1);

  const bracketPos = doc.indexOf("[");
  const bracketMatch = matchBrackets(state, bracketPos, 1);
  assert.ok(bracketMatch && bracketMatch.matched);
  assert.equal(bracketMatch.end?.from, doc.indexOf("]"));

  const line1 = state.doc.line(1);
  assert.deepEqual(foldable(state, line1.from, line1.to), {
    from: 1,
    to: doc.length - 1,
  });

  const line2 = state.doc.line(2);
  assert.deepEqual(foldable(state, line2.from, line2.to), {
    from: bracketPos + 1,
    to: doc.indexOf("]"),
  });
});

test("UTF-16 emoji, ZWJ sequences, CJK, and surrogate-pair half edits remain exact", () => {
  const jsonLang = createJsonLoomLanguage();
  const doc = '{"emoji": "😀", "zwj": "👨‍👩‍👧‍👦", "jp": "日本語", "n": 7}';
  let state = EditorState.create({ doc, extensions: [jsonLang.support] });

  assert.equal(syntaxTree(state).length, doc.length);
  const numPos = doc.lastIndexOf("7");
  assert.equal(syntaxTree(state).resolveInner(numPos, 1).name, "NumberToken");

  state = state.update({
    changes: { from: numPos, to: numPos + 1, insert: "99" },
  }).state;
  assert.equal(syntaxTree(state).length, state.doc.length);
  assert.equal(syntaxTree(state).resolveInner(numPos, 1).name, "NumberToken");
  assert.deepEqual(jsonLang.diagnostics(state), []);

  // Surrogate-pair half-replacement: "😀" -> "😁" stays on the incremental applyEdits path
  const emojiReuseCounts = [];
  const emojiLang = createJsonLoomLanguage({
    onReuseCount: (n) => emojiReuseCounts.push(n),
  });
  const entries = Array.from(
    { length: 120 },
    (_, i) => `"member_${String(i).padStart(3, "0")}": ${i === 40 ? '"😀"' : "true"}`,
  );
  const emojiDoc = `{${entries.join(", ")}}`;
  let emojiState = EditorState.create({
    doc: emojiDoc,
    extensions: [emojiLang.support],
  });
  const lowSurrogatePos = emojiDoc.indexOf("😀") + 1;
  emojiState = emojiState.update({
    changes: { from: lowSurrogatePos, to: lowSurrogatePos + 1, insert: "😁"[1] },
  }).state;
  assert.equal(emojiState.doc.toString(), emojiDoc.replace("😀", "😁"));
  assert.equal(syntaxTree(emojiState).length, emojiState.doc.length);
  assert.deepEqual(emojiLang.diagnostics(emojiState), []);
  assert.ok(
    emojiReuseCounts.length === 1 && emojiReuseCounts[0] > 0,
    `expected incremental reuse on surrogate-pair edit, got ${emojiReuseCounts}`,
  );

  // Adjacent surrogate-pair edits in the same transaction merge cleanly
  let adjState = EditorState.create({ doc: '"😀😀"', extensions: [jsonLang.support] });
  adjState = adjState.update({
    changes: [
      { from: 2, to: 3, insert: "😁"[1] },
      { from: 4, to: 5, insert: "😂"[1] },
    ],
  }).state;
  assert.equal(adjState.doc.toString(), '"😁😂"');
  assert.equal(syntaxTree(adjState).length, adjState.doc.length);
  assert.deepEqual(jsonLang.diagnostics(adjState), []);
});

test("empty document produces length-0 RootNode and explicit diagnostic", () => {
  const jsonLang = createJsonLoomLanguage();
  const state = EditorState.create({ doc: "", extensions: [jsonLang.support] });
  const tree = syntaxTree(state);
  assert.equal(tree.type.name, "RootNode");
  assert.equal(tree.length, 0);
  assert.ok(jsonLang.diagnostics(state).length > 0);
});

test("editor-friendly recovery preserves enclosing nodes on unclosed inputs for completion", () => {
  const jsonLang = createJsonLoomLanguage();

  for (const [doc, probePos, expectedEnclosing] of [
    ['{"a": "hel', 10, ["MemberNode", "ObjectNode"]],
    ['{"a": [1,', 9, ["ArrayNode", "ObjectNode"]],
    ['{"a": [1, ', 9, ["ArrayNode", "ObjectNode"]],
    ['{"a": ', 5, ["MemberNode", "ObjectNode"]],
  ]) {
    const state = EditorState.create({ doc, extensions: [jsonLang.support] });
    const tree = syntaxTree(state);
    assert.equal(tree.length, doc.length);
    const ancestors = collectAncestors(tree, probePos, -1);
    for (const expected of expectedEnclosing) {
      assert.ok(
        ancestors.includes(expected),
        `For "${doc}", expected enclosing ${expected} in [${ancestors.join(" -> ")}]`,
      );
    }
    assert.ok(jsonLang.diagnostics(state).length > 0);
  }
});

test("large document (>3000 chars InitViewport) keeps syntaxTreeAvailable() === true", () => {
  const jsonLang = createJsonLoomLanguage();
  const entries = [];
  for (let i = 0; i < 250; i++) {
    entries.push(`"field_${i}": ${i}`);
  }
  const doc = `{${entries.join(", ")}}`;
  assert.ok(doc.length > 3500);

  const state = EditorState.create({ doc, extensions: [jsonLang.support] });
  assert.equal(syntaxTree(state).length, doc.length);
  assert.equal(syntaxTreeAvailable(state), true);
  assert.equal(syntaxTreeAvailable(state, doc.length), true);
});

test("linter maps real diagnostics, rejects stale DiagnosticFix actions, and refuses silent (0,0) spans", () => {
  const jsonLang = createJsonLoomLanguage();
  const invalidDoc = '{"a": @}';
  const state = EditorState.create({
    doc: invalidDoc,
    extensions: [jsonLang.support, createLoomLinter(jsonLang)],
  });

  const cm6Diags = mapDiagnosticsToCM6(
    jsonLang.diagnostics(state),
    state.doc,
  );
  assert.ok(cm6Diags.length > 0);
  assert.equal(cm6Diags[0].severity, "error");
  assert.ok(cm6Diags[0].from >= 0 && cm6Diags[0].to <= invalidDoc.length);

  // Unlocated diagnostic handling: throw (default), skip, callback
  const unlocated = [
    { severity: "warning", message: "Document-level warning" },
  ];
  const sampleDoc = Text.of(["0123456789"]);
  assert.throws(
    () => mapDiagnosticsToCM6(unlocated, sampleDoc),
    (err) => err instanceof LoomBridgeError && err.code === "UNLOCATED_DIAGNOSTIC",
  );
  assert.deepEqual(
    mapDiagnosticsToCM6(unlocated, sampleDoc, { onUnlocated: "skip" }),
    [],
  );
  const captured = [];
  assert.deepEqual(
    mapDiagnosticsToCM6(unlocated, sampleDoc, {
      onUnlocated: (d) => captured.push(d.message),
    }),
    [],
  );
  assert.deepEqual(captured, ["Document-level warning"]);

  // DiagnosticFix -> CM6 Action[] applies cleanly on the exact originating doc
  let s0 = EditorState.create({
    doc: "[0, x]",
    extensions: [jsonLang.support, createLoomLinter(jsonLang)],
  });
  const withFix = [
    {
      source: "json(E001)",
      severity: "error",
      message: "Replace x with 1",
      span: { from: 4, to: 5 },
      fixes: [
        {
          title: "Replace with 1",
          edits: [{ from: 4, to: 5, replacement: "1" }],
        },
      ],
    },
  ];
  const mapped = mapDiagnosticsToCM6(withFix, s0.doc);
  assert.equal(mapped.length, 1);
  assert.equal(mapped[0].source, "json(E001)");
  assert.equal(mapped[0].actions?.length, 1);

  // Attach diagnostics via real CM6 setDiagnostics
  s0 = s0.update(setDiagnostics(s0, mapped)).state;

  // Fresh application on unchanged doc succeeds
  let freshResult = null;
  mapped[0].actions[0].apply(
    {
      state: s0,
      dispatch: (spec) => {
        freshResult = s0.update(spec).state.doc.toString();
      },
    },
    4,
    5,
  );
  assert.equal(freshResult, "[0, 1]");

  // Stale application after inserting two leading spaces must NOT overwrite ','
  const s1 = s0.update({ changes: { from: 0, to: 0, insert: "  " } }).state;
  assert.equal(s1.doc.toString(), "  [0, x]");

  const moved = [];
  forEachDiagnostic(s1, (d, from, to) => moved.push({ d, from, to }));
  assert.equal(moved.length, 1);
  assert.equal(moved[0].from, 6);
  assert.equal(moved[0].to, 7);

  let staleDispatched = false;
  let forceCalled = false;
  moved[0].d.actions[0].apply(
    {
      state: s1,
      dispatch: () => {
        staleDispatched = true;
      },
      plugin: () => ({
        force: () => {
          forceCalled = true;
        },
      }),
    },
    moved[0].from,
    moved[0].to,
  );
  assert.equal(staleDispatched, false, "stale DiagnosticFix must not dispatch edits");
  assert.equal(forceCalled, true, "stale DiagnosticFix should trigger forceLinting");
  assert.equal(s1.doc.toString(), "  [0, x]");
});

test("DiagnosticFix rejects surrogate-pair splits, unpaired surrogates, non-integers, and overlapping edits", () => {
  const emojiDoc = Text.of(['"😀"']);
  const makeFixDiag = (edits, span = { from: 0, to: emojiDoc.length }) => [
    {
      severity: "error",
      message: "Bad fix",
      span,
      fixes: [{ title: "Apply fix", edits }],
    },
  ];

  // Surrogate-pair split at start or end must fail before any Action/dispatch exists
  for (const edits of [
    [{ from: 2, to: 3, replacement: "x" }],
    [{ from: 1, to: 2, replacement: "x" }],
    // Unpaired surrogate in replacement
    [{ from: 1, to: 3, replacement: "😁"[0] }],
    // Negative and non-integer bounds
    [{ from: -1, to: 1, replacement: "x" }],
    [{ from: 1.5, to: 3, replacement: "x" }],
    [{ from: 1, to: Number.NaN, replacement: "x" }],
    // Overlapping ranges and duplicate point insertions
    [
      { from: 0, to: 3, replacement: "a" },
      { from: 2, to: 4, replacement: "b" },
    ],
    [
      { from: 1, to: 1, replacement: "a" },
      { from: 1, to: 1, replacement: "b" },
    ],
  ]) {
    assert.throws(
      () => mapDiagnosticsToCM6(makeFixDiag(edits), emojiDoc),
      (err) => err instanceof LoomBridgeError && err.code === "INVALID_DIAGNOSTIC_SPAN",
    );
  }

  // Diagnostic span itself also rejects negative / non-integer bounds
  assert.throws(
    () =>
      mapDiagnosticsToCM6(
        [{ severity: "error", message: "Bad span", span: { from: -1, to: 1 } }],
        emojiDoc,
      ),
    (err) => err instanceof LoomBridgeError && err.code === "INVALID_DIAGNOSTIC_SPAN",
  );

  // Valid non-overlapping multi-edit (including unsorted and adjacent ranges) succeeds
  const jsonLang = createJsonLoomLanguage();
  const s0 = EditorState.create({ doc: "[x, y]", extensions: [jsonLang.support] });
  const mapped = mapDiagnosticsToCM6(
    [
      {
        severity: "error",
        message: "Replace both",
        span: { from: 1, to: 5 },
        fixes: [
          {
            title: "Replace x and y",
            edits: [
              { from: 4, to: 5, replacement: "2" },
              { from: 1, to: 2, replacement: "1" },
            ],
          },
        ],
      },
    ],
    s0.doc,
  );
  let appliedDoc = null;
  mapped[0].actions[0].apply(
    {
      state: s0,
      dispatch: (spec) => {
        appliedDoc = s0.update(spec).state.doc.toString();
      },
    },
    1,
    5,
  );
  assert.equal(appliedDoc, "[1, 2]");
});

test("strict validation, Int32Array FlatTreeCursor immutability, and LoomLezerParser range contract", () => {
  // Malformed specs fail loud
  const badSpecs = [
    "{not-json",
    "[]",
    JSON.stringify({ topId: 0, nodes: [{ id: 1, name: "Root", top: true }] }),
    JSON.stringify({ topId: 1, nodes: [] }),
    JSON.stringify({ topId: 1, nodes: [{ id: 2, name: "Root", top: true }] }),
    JSON.stringify({ topId: 1, nodes: [{ id: 1, name: "Root" }] }),
    JSON.stringify({
      topId: 1,
      nodes: [
        { id: 1, name: "Root", top: true },
        { id: 2, name: "Root" },
      ],
    }),
    JSON.stringify({
      topId: 1,
      nodes: [
        { id: 1, name: "Root", top: true, closedBy: ["MissingNode"] },
      ],
    }),
  ];
  for (const raw of badSpecs) {
    assert.throws(
      () => validateSpec(raw),
      (err) => err instanceof LoomBridgeError && err.code === "INVALID_SPEC_JSON",
    );
  }

  // Int32Array via FlatTreeCursor + buffer poisoning immutability
  const nodeSet = buildNodeSet(jsonFfi.spec_json());
  const session = createJsonLoomSession('{"k": 1}');
  const slice = session.exportTree();
  const int32 = Int32Array.from(slice.buffer);
  const tree = buildTreeFromFlatSlice(
    { topId: slice.topId, length: slice.length, buffer: int32 },
    nodeSet,
  );
  int32.fill(0x7fffffff);
  assert.equal(tree.type.name, "RootNode");
  assert.equal(tree.length, 8);
  assert.equal(tree.resolveInner(2, 1).name, "StringToken");
  assert.ok(new FlatTreeCursor(int32).pos === int32.length);

  // Invalid flat buffer / unknown topId
  assert.throws(
    () => buildTreeFromFlatSlice({ topId: slice.topId, length: 8, buffer: [1, 2, 3] }, nodeSet),
    (err) => err instanceof LoomBridgeError && err.code === "INVALID_FLAT_BUFFER",
  );
  assert.throws(
    () => buildTreeFromFlatSlice({ topId: 999, length: 8, buffer: [] }, nodeSet),
    (err) => err instanceof LoomBridgeError && err.code === "UNKNOWN_TOP_ID",
  );

  // Standalone LoomLezerParser: full document
  const standalone = new LoomLezerParser(nodeSet, (src) => {
    const s = createJsonLoomSession(src);
    return s.exportTree();
  });
  const standaloneTree = standalone.parse('{"a": 1}');
  assert.equal(standaloneTree.type.name, "RootNode");
  assert.equal(standaloneTree.length, 8);
  assert.equal(hasErrorNode(standaloneTree), false);

  // Standalone LoomLezerParser: single sub-range (e.g. parseMixed embedded region)
  const rangedTree = standalone.parse("xx[1]yy", [], [{ from: 2, to: 5 }]);
  assert.equal(rangedTree.type.name, "RootNode");
  assert.equal(rangedTree.length, 3);
  assert.equal(hasErrorNode(rangedTree), false);
  assert.equal(rangedTree.resolveInner(1, 1).name, "NumberToken");

  // Standalone LoomLezerParser: discontinuous multi-range fails loudly
  assert.throws(
    () =>
      standalone.parse("xx[1]yy[2]zz", [], [
        { from: 2, to: 5 },
        { from: 7, to: 10 },
      ]),
    (err) => err instanceof LoomBridgeError && err.code === "UNSUPPORTED_PARSE_RANGES",
  );

  // Standalone LoomLezerParser: out-of-bounds range fails loudly
  assert.throws(
    () => standalone.parse("[1]", [], [{ from: 0, to: 99 }]),
    (err) => err instanceof LoomBridgeError && err.code === "UNSUPPORTED_PARSE_RANGES",
  );

  // Calling CM6 synced parser outside CM6 fails loudly
  const jsonLang = createJsonLoomLanguage();
  assert.throws(
    () => jsonLang.language.parser.parse('{"a": 1}'),
    (err) => err instanceof LoomBridgeError && err.code === "MISSING_PARSE_CONTEXT",
  );
});

const hostNodeSet = new NodeSet([
  NodeType.none,
  NodeType.define({ id: 1, name: "HostDocument", top: true }),
  NodeType.define({ id: 2, name: "JsonFence" }),
  NodeType.define({ id: 3, name: "JsonBody" }),
]);

/**
 * Minimal host parser recognizing ` ```json\n...\n``` ` fences and optionally
 * applying an `@lezer/common` `parseMixed` wrapper to `JsonBody` nodes.
 */
class FencedHostParser extends Parser {
  constructor(wrapper = null) {
    super();
    this.wrapper = wrapper;
  }

  createParse(input, fragments, ranges) {
    const doc = input.read(0, input.length);
    const buffer = [];
    const fenceRe = /```json\n([\s\S]*?)```/g;
    let match;
    while ((match = fenceRe.exec(doc)) !== null) {
      const fenceFrom = match.index;
      const fenceTo = fenceFrom + match[0].length;
      const bodyFrom = fenceFrom + "```json\n".length;
      const bodyTo = fenceTo - "```".length;
      // Postfix 4-tuple: JsonBody inside JsonFence
      buffer.push(3, bodyFrom, bodyTo, 4);
      buffer.push(2, fenceFrom, fenceTo, 8);
    }
    const baseTree = Tree.build({
      buffer,
      nodeSet: hostNodeSet,
      topID: 1,
      length: doc.length,
    });
    const baseParse = {
      parsedPos: doc.length,
      stoppedAt: null,
      stopAt() {},
      advance() {
        return baseTree;
      },
    };
    return this.wrapper
      ? this.wrapper(baseParse, input, fragments, ranges)
      : baseParse;
  }
}

function createFencedHostSupport(embeddedParser) {
  const wrapper = parseMixed((node) => {
    if (node.type.name === "JsonBody") {
      return { parser: embeddedParser };
    }
    return null;
  });
  const lang = new Language(
    defineLanguageFacet(),
    new FencedHostParser(wrapper),
    [],
    "fenced-host",
  );
  return new LanguageSupport(lang);
}

test("CM6 parseMixed embeds LoomLezerParser at non-zero offsets, handles errors, empty blocks, live edits, and length guards", () => {
  const nodeSet = buildNodeSet(jsonFfi.spec_json());
  const embeddedJson = new LoomLezerParser(nodeSet, (src) => {
    const s = createJsonLoomSession(src);
    return s.exportTree();
  });
  const hostSupport = createFencedHostSupport(embeddedJson);

  // (a) Valid embedded JSON at range.from > 0
  const docValid = 'prefix text\n```json\n{"k": 42}\n```\nsuffix';
  let state = EditorState.create({ doc: docValid, extensions: [hostSupport] });
  let tree = syntaxTree(state);
  assert.equal(tree.length, docValid.length);
  assert.equal(hasErrorNode(tree), false);
  const numPos = docValid.indexOf("42");
  assert.ok(numPos > 10);
  assert.equal(tree.resolveInner(numPos, 1).name, "NumberToken");
  assert.equal(tree.resolve(numPos, 1).name, "NumberToken");
  const keyPos = docValid.indexOf('"k"') + 1;
  assert.deepEqual(collectAncestors(tree, keyPos, 1), [
    "StringToken",
    "MemberNode",
    "ObjectNode",
    "RootNode",
    "JsonFence",
    "HostDocument",
  ]);

  // (b) Syntax errors inside embedded JSON block stay localized to the embedded tree
  const docError = 'header\n```json\n{"bad": @}\n```\nfooter';
  const errState = EditorState.create({ doc: docError, extensions: [hostSupport] });
  const errTree = syntaxTree(errState);
  assert.equal(errTree.length, docError.length);
  assert.equal(hasErrorNode(errTree), true);
  assert.equal(errTree.resolveInner(0, 1).name, "HostDocument");

  // (c) Empty embedded JSON block (range.from === range.to)
  const docEmpty = "lead\n```json\n```\ntrail";
  const emptyState = EditorState.create({ doc: docEmpty, extensions: [hostSupport] });
  const emptyTree = syntaxTree(emptyState);
  assert.equal(emptyTree.length, docEmpty.length);
  const emptyBodyPos = docEmpty.indexOf("```json\n") + "```json\n".length;
  const mountedRoots = [];
  emptyTree.iterate({
    enter(node) {
      if (node.name === "RootNode") {
        mountedRoots.push({ from: node.from, to: node.to });
      }
    },
  });
  assert.deepEqual(mountedRoots, [{ from: emptyBodyPos, to: emptyBodyPos }]);

  // (d) Live EditorState updates: prefix shift, interior edit, and block deletion
  // 1. Prefix shift before fence
  state = state.update({
    changes: { from: 0, to: 0, insert: "EXTRA PREFIX " },
  }).state;
  tree = syntaxTree(state);
  const shiftedNumPos = state.doc.toString().indexOf("42");
  assert.equal(shiftedNumPos, numPos + "EXTRA PREFIX ".length);
  assert.equal(tree.resolveInner(shiftedNumPos, 1).name, "NumberToken");

  // 2. Interior edit inside embedded JSON block
  state = state.update({
    changes: { from: shiftedNumPos, to: shiftedNumPos + 2, insert: "true" },
  }).state;
  tree = syntaxTree(state);
  const boolPos = state.doc.toString().indexOf("true");
  assert.equal(tree.resolveInner(boolPos, 1).name, "TrueKeyword");
  assert.equal(hasErrorNode(tree), false);

  // 3. Delete the entire fenced block
  const fenceStart = state.doc.toString().indexOf("```json");
  const fenceEnd = state.doc.toString().indexOf("```", fenceStart + 7) + 3;
  state = state.update({
    changes: { from: fenceStart, to: fenceEnd, insert: "" },
  }).state;
  tree = syntaxTree(state);
  assert.equal(tree.length, state.doc.length);
  assert.equal(tree.resolveInner(0, 1).name, "HostDocument");

  // (e) Fail-fast guards:
  // 1. Malformed/shifted FlatTreeSlice length throws INVALID_FLAT_BUFFER
  const badLengthParser = new LoomLezerParser(nodeSet, (src) => {
    const s = createJsonLoomSession(src);
    const slice = s.exportTree();
    return { ...slice, length: slice.length + 10 };
  });
  assert.throws(
    () => badLengthParser.parse("xx[1]yy", [], [{ from: 2, to: 5 }]),
    (err) => err instanceof LoomBridgeError && err.code === "INVALID_FLAT_BUFFER",
  );

  // 2. LoomSyncedParser rejects sub-range parseMixed calls with UNSUPPORTED_PARSE_RANGES
  const syncedLang = createJsonLoomLanguage();
  const badHostSupport = createFencedHostSupport(syncedLang.language.parser);
  assert.throws(
    () => {
      const badState = EditorState.create({
        doc: docValid,
        extensions: [badHostSupport],
      });
      syntaxTree(badState);
    },
    (err) => err instanceof LoomBridgeError && err.code === "UNSUPPORTED_PARSE_RANGES",
  );
});

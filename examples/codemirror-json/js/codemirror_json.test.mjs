import assert from "node:assert/strict";
import test from "node:test";
import {
  foldable,
  matchBrackets,
  syntaxTree,
  syntaxTreeAvailable,
} from "@codemirror/language";
import { Compartment, EditorState } from "@codemirror/state";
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

test("UTF-16 emoji, ZWJ sequences, and CJK offsets remain exact across edits", () => {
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

test("linter maps real diagnostics, DiagnosticFix actions, and refuses silent (0,0) spans", () => {
  const jsonLang = createJsonLoomLanguage();
  const invalidDoc = '{"a": @}';
  const state = EditorState.create({
    doc: invalidDoc,
    extensions: [jsonLang.support, createLoomLinter(jsonLang)],
  });

  const cm6Diags = mapDiagnosticsToCM6(
    jsonLang.diagnostics(state),
    state.doc.length,
  );
  assert.ok(cm6Diags.length > 0);
  assert.equal(cm6Diags[0].severity, "error");
  assert.ok(cm6Diags[0].from >= 0 && cm6Diags[0].to <= invalidDoc.length);

  // Label-less diagnostic policy: throw (default), skip, callback
  const unlocated = [
    { severity: "warning", message: "Document-level warning", labels: [] },
  ];
  assert.throws(
    () => mapDiagnosticsToCM6(unlocated, 10),
    (err) => err instanceof LoomBridgeError && err.code === "UNLOCATED_DIAGNOSTIC",
  );
  assert.deepEqual(
    mapDiagnosticsToCM6(unlocated, 10, { unlocatedPolicy: "skip" }),
    [],
  );
  const captured = [];
  assert.deepEqual(
    mapDiagnosticsToCM6(unlocated, 10, {
      unlocatedPolicy: "callback",
      onUnlocated: (d) => captured.push(d.message),
    }),
    [],
  );
  assert.deepEqual(captured, ["Document-level warning"]);

  // DiagnosticFix -> CM6 Action[]
  const withFix = [
    {
      origin: "json",
      code: "E001",
      severity: "error",
      message: "Unexpected token",
      labels: [{ style: "primary", from: 6, to: 7 }],
      fixes: [
        {
          title: "Replace with null",
          applicability: "always",
          edits: [{ from: 6, to: 7, replacement: "null" }],
        },
      ],
    },
  ];
  const mapped = mapDiagnosticsToCM6(withFix, invalidDoc.length);
  assert.equal(mapped.length, 1);
  assert.equal(mapped[0].source, "json(E001)");
  assert.equal(mapped[0].actions?.length, 1);
  let dispatched = null;
  mapped[0].actions[0].apply({ dispatch: (tr) => (dispatched = tr) }, 6, 7);
  assert.deepEqual(dispatched, {
    changes: [{ from: 6, to: 7, insert: "null" }],
  });
});

test("strict validation, Int32Array FlatTreeCursor immutability, and standalone LoomLezerParser", () => {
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

  // Standalone LoomLezerParser
  const standalone = new LoomLezerParser(nodeSet, (src) => {
    const s = createJsonLoomSession(src);
    return s.exportTree();
  });
  const standaloneTree = standalone.parse('{"a": 1}');
  assert.equal(standaloneTree.type.name, "RootNode");
  assert.equal(standaloneTree.length, 8);

  // Calling CM6 synced parser outside CM6 fails loudly
  const jsonLang = createJsonLoomLanguage();
  assert.throws(
    () => jsonLang.language.parser.parse('{"a": 1}'),
    (err) => err instanceof LoomBridgeError && err.code === "MISSING_PARSE_CONTEXT",
  );
});

import { performance } from "node:perf_hooks";
import { syntaxTree } from "@codemirror/language";
import { EditorState } from "@codemirror/state";
import { createJsonLoomLanguage } from "./json_language.mjs";

function makeJsonOfSize(targetBytes) {
  const entries = [];
  let len = 2;
  let i = 0;
  while (len < targetBytes) {
    const entry = `"key_${String(i).padStart(5, "0")}": ${i % 2 === 0 ? "true" : "false"}`;
    entries.push(entry);
    len += entry.length + 2;
    i++;
  }
  return `{${entries.join(", ")}}`;
}

function median(values) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.floor(sorted.length / 2)];
}

for (const targetBytes of [1024, 8192, 51200, 204800]) {
  let lastReuse = 0;
  const jsonLang = createJsonLoomLanguage({
    onReuseCount: (n) => {
      lastReuse = n;
    },
  });
  const doc = makeJsonOfSize(targetBytes);
  const t0 = performance.now();
  let state = EditorState.create({ doc, extensions: [jsonLang.support] });
  const initMs = performance.now() - t0;

  // Toggle a boolean near the middle of the document
  const midAnchor = doc.indexOf("true", Math.floor(doc.length / 2));
  const samples = [];
  let current = "true";
  for (let i = 0; i < 15; i++) {
    const next = current === "true" ? "false" : "true";
    const s = performance.now();
    state = state.update({
      changes: { from: midAnchor, to: midAnchor + current.length, insert: next },
    }).state;
    const tree = syntaxTree(state);
    if (tree.length !== state.doc.length) {
      throw new Error("Tree length mismatch");
    }
    const elapsed = performance.now() - s;
    if (i >= 5) samples.push(elapsed);
    current = next;
  }

  console.log(
    `${(doc.length / 1024).toFixed(1).padStart(5)} KB | init=${initMs.toFixed(2).padStart(6)} ms | edit(median)=${median(samples).toFixed(2).padStart(6)} ms | reuse_count=${lastReuse}`,
  );
}

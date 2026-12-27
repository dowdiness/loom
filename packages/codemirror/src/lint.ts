import {
  type Action,
  type Diagnostic as CM6Diagnostic,
  forceLinting,
  linter,
} from "@codemirror/lint";
import type { Extension, Text } from "@codemirror/state";
import type { LoomLanguageHandle } from "./codemirror.js";
import {
  LoomBridgeError,
  type LoomDiagnostic,
  type LoomDiagnosticEdit,
} from "./protocol.js";
import { hasUnpairedSurrogate, splitsSurrogatePair } from "./utf16.js";

/**
 * How `mapDiagnosticsToCM6` handles Loom diagnostics that carry no primary span.
 *
 * - `"throw"` (default): throw `LoomBridgeError("UNLOCATED_DIAGNOSTIC")` — never
 *   silently fabricate `(0, 0)` spans.
 * - `"skip"`: omit unlocated diagnostics from the CodeMirror lint list.
 * - `(diagnostic) => void`: forward to a caller-supplied handler.
 */
export type UnlocatedDiagnosticHandler =
  | "throw"
  | "skip"
  | ((diagnostic: LoomDiagnostic) => void);

export interface LoomLinterOptions {
  readonly onUnlocated?: UnlocatedDiagnosticHandler;
  /** Debounce delay passed to CodeMirror's `linter()` (default: 250 ms). */
  readonly delay?: number;
}

function validateSpanBounds(
  from: number,
  to: number,
  docLength: number,
  context: string,
): void {
  if (
    !Number.isInteger(from) ||
    !Number.isInteger(to) ||
    from < 0 ||
    from > to ||
    to > docLength
  ) {
    throw new LoomBridgeError(
      "INVALID_DIAGNOSTIC_SPAN",
      `${context} [${from}, ${to}] is out of bounds or not a non-negative integer range for document length ${docLength}`,
    );
  }
}

function validateFixEdits(
  edits: readonly LoomDiagnosticEdit[],
  doc: Text,
  fixTitle: string,
): void {
  for (const edit of edits) {
    validateSpanBounds(
      edit.from,
      edit.to,
      doc.length,
      `DiagnosticFix "${fixTitle}" edit`,
    );
    if (
      splitsSurrogatePair(doc, edit.from) ||
      splitsSurrogatePair(doc, edit.to)
    ) {
      throw new LoomBridgeError(
        "INVALID_DIAGNOSTIC_SPAN",
        `DiagnosticFix "${fixTitle}" edit [${edit.from}, ${edit.to}] splits a UTF-16 surrogate pair`,
      );
    }
    if (hasUnpairedSurrogate(edit.replacement)) {
      throw new LoomBridgeError(
        "INVALID_DIAGNOSTIC_SPAN",
        `DiagnosticFix "${fixTitle}" replacement contains an unpaired UTF-16 surrogate`,
      );
    }
  }

  if (edits.length > 1) {
    const sorted = [...edits].sort((a, b) => a.from - b.from || a.to - b.to);
    for (let i = 1; i < sorted.length; i++) {
      const prev = sorted[i - 1]!;
      const curr = sorted[i]!;
      if (
        prev.to > curr.from ||
        (prev.from === curr.from && prev.to === curr.to)
      ) {
        throw new LoomBridgeError(
          "INVALID_DIAGNOSTIC_SPAN",
          `DiagnosticFix "${fixTitle}" contains overlapping edits [${prev.from}, ${prev.to}] and [${curr.from}, ${curr.to}]`,
        );
      }
    }
  }
}

function mapFixesToActions(
  diag: LoomDiagnostic,
  doc: Text,
): Action[] | undefined {
  if (!diag.fixes || diag.fixes.length === 0) return undefined;
  const actions: Action[] = [];
  for (const fix of diag.fixes) {
    validateFixEdits(fix.edits, doc, fix.title);
    actions.push({
      name: fix.title,
      apply(view) {
        // Guard against stale quick-fixes: CodeMirror maps diagnostic spans
        // across edits, but a multi-edit DiagnosticFix's absolute offsets are
        // only valid for the exact immutable `Text` snapshot it was created on.
        if (view.state.doc !== doc) {
          forceLinting(view);
          return;
        }
        view.dispatch({
          changes: fix.edits.map((e) => ({
            from: e.from,
            to: e.to,
            insert: e.replacement,
          })),
        });
      },
    });
  }
  return actions;
}

/**
 * Convert Loom diagnostics into CodeMirror 6 `@codemirror/lint` diagnostics.
 *
 * Strictly validates UTF-16 span bounds, surrogate-pair boundaries, and
 * non-overlapping `DiagnosticFix` edits against `doc`; captures `doc` so
 * `DiagnosticFix` actions refuse to apply stale offsets after subsequent edits;
 * and refuses to silently fabricate `(0, 0)` spans for unlocated diagnostics.
 */
export function mapDiagnosticsToCM6(
  diagnostics: readonly LoomDiagnostic[],
  doc: Text,
  options: Pick<LoomLinterOptions, "onUnlocated"> = {},
): CM6Diagnostic[] {
  const onUnlocated = options.onUnlocated ?? "throw";
  const result: CM6Diagnostic[] = [];

  for (const diag of diagnostics) {
    if (!diag.span) {
      if (onUnlocated === "throw") {
        throw new LoomBridgeError(
          "UNLOCATED_DIAGNOSTIC",
          `Diagnostic "${diag.message}" has no primary span; pass onUnlocated ("skip" or a callback) to handle document-level diagnostics explicitly`,
        );
      }
      if (typeof onUnlocated === "function") {
        onUnlocated(diag);
      }
      continue;
    }

    const { from, to } = diag.span;
    validateSpanBounds(from, to, doc.length, `Diagnostic "${diag.message}" span`);

    const actions = mapFixesToActions(diag, doc);
    result.push({
      from,
      to,
      severity: diag.severity,
      message: diag.message,
      ...(diag.source !== undefined ? { source: diag.source } : {}),
      ...(actions !== undefined ? { actions } : {}),
    });
  }

  return result;
}

/**
 * Create a CodeMirror 6 `linter()` extension backed by the diagnostics already
 * captured in `handle`'s `StateField` (zero double-parsing).
 */
export function createLoomLinter(
  handle: LoomLanguageHandle,
  options: LoomLinterOptions = {},
): Extension {
  return linter(
    (view) =>
      mapDiagnosticsToCM6(
        handle.diagnostics(view.state),
        view.state.doc,
        options,
      ),
    options.delay !== undefined ? { delay: options.delay } : undefined,
  );
}

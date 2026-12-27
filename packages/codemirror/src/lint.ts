import {
  type Action,
  type Diagnostic as CM6Diagnostic,
  forceLinting,
  linter,
} from "@codemirror/lint";
import type { Extension, Text } from "@codemirror/state";
import type { LoomLanguageHandle } from "./codemirror.js";
import { LoomBridgeError, type LoomDiagnostic } from "./protocol.js";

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

function mapFixesToActions(
  diag: LoomDiagnostic,
  doc: Text,
): Action[] | undefined {
  if (!diag.fixes || diag.fixes.length === 0) return undefined;
  const actions: Action[] = [];
  for (const fix of diag.fixes) {
    for (const edit of fix.edits) {
      if (edit.from > edit.to || edit.to > doc.length) {
        throw new LoomBridgeError(
          "INVALID_DIAGNOSTIC_SPAN",
          `DiagnosticFix "${fix.title}" edit [${edit.from}, ${edit.to}] is out of bounds for document length ${doc.length}`,
        );
      }
    }
    actions.push({
      name: fix.title,
      apply(view) {
        // Guard against stale quick-fixes: CodeMirror maps diagnostic spans
        // across edits, but a multi-edit DiagnosticFix's absolute offsets are
        // only valid for the exact immutable `Text` snapshot it was created on.
        if (view.state.doc !== doc) {
          if (typeof view.plugin === "function") {
            forceLinting(view);
          }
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
 * Strictly validates UTF-16 span bounds against `doc`, captures `doc` so
 * `DiagnosticFix` actions refuse to apply stale offsets after subsequent edits,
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
    if (from > to || to > doc.length) {
      throw new LoomBridgeError(
        "INVALID_DIAGNOSTIC_SPAN",
        `Diagnostic "${diag.message}" span [${from}, ${to}] is out of bounds for document length ${doc.length}`,
      );
    }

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

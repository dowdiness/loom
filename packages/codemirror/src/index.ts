export {
  type FlatTreeSlice,
  LoomBridgeError,
  type LoomBridgeErrorCode,
  type LoomDiagnostic,
  type LoomDiagnosticEdit,
  type LoomDiagnosticFix,
  type LoomDiagnosticLabel,
  type LoomSession,
  type LoomSeverity,
  parseDiagnosticsJson,
} from "./protocol.js";

export {
  type BuildNodeSetOptions,
  FlatTreeCursor,
  LoomLezerParser,
  type SpecNode,
  type TreeExportSpecJson,
  buildNodeSet,
  buildTreeFromFlatSlice,
  validateSpec,
} from "./lezer.js";

export {
  type LoomLanguageConfig,
  type LoomLanguageHandle,
  createLoomLanguage,
} from "./codemirror.js";

export {
  type LoomLinterOptions,
  type UnlocatedDiagnosticPolicy,
  createLoomLinter,
  mapDiagnosticsToCM6,
} from "./lint.js";

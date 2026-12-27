import type { Text } from "@codemirror/state";

function isHighSurrogate(code: number): boolean {
  return code >= 0xd800 && code <= 0xdbff;
}

function isLowSurrogate(code: number): boolean {
  return code >= 0xdc00 && code <= 0xdfff;
}

/**
 * Return `true` when UTF-16 offset `pos` falls between the high and low
 * surrogates of a surrogate pair in `doc`.
 */
export function splitsSurrogatePair(doc: Text, pos: number): boolean {
  if (pos <= 0 || pos >= doc.length) return false;
  const pair = doc.sliceString(pos - 1, pos + 1);
  return (
    pair.length === 2 &&
    isHighSurrogate(pair.charCodeAt(0)) &&
    isLowSurrogate(pair.charCodeAt(1))
  );
}

/**
 * Return `true` when `text` contains any lone (unpaired) UTF-16 surrogate.
 */
export function hasUnpairedSurrogate(text: string): boolean {
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (isHighSurrogate(code)) {
      if (i + 1 >= text.length || !isLowSurrogate(text.charCodeAt(i + 1))) {
        return true;
      }
      i++;
    } else if (isLowSurrogate(code)) {
      return true;
    }
  }
  return false;
}

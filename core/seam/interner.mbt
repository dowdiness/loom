///|
/// Session-scoped token intern table.
///
/// Deduplicates CstToken objects by (kind, text): every call to
/// intern with the same arguments returns a structurally equal token.
///
/// Lifetime: own one TokenInterner per parse session (e.g. per IncrementalParser).
/// The GC collects the TokenInterner and all its tokens when the owner is dropped.
/// Not thread-safe.
///
/// Key design: two-level map (RawKind → (StringView → CstToken)).
/// On the hot hit path, lookup uses the caller's StringView directly
/// with zero allocation. Misses copy the token text once into a canonical
/// short string owned by the interner, then store both the key and token as
/// spans into that canonical text. This keeps global interners from retaining
/// full historical source buffers when callers pass source-backed spans.
///
struct TokenInterner {
  map : @hashmap.HashMap[RawKind, @hashmap.HashMap[StringView, CstToken]]
}

///|
/// Create a new empty TokenInterner.
pub fn TokenInterner::TokenInterner() -> TokenInterner {
  { map: @hashmap.HashMap([]), }
}

///|
/// Return the canonical CstToken for (kind, text).
/// On first call for a given pair: owns one canonical copy of `text` and stores
/// a token spanning that copy. On subsequent calls: returns the stored object
/// (same heap reference). Hit path is zero-alloc — StringView lookup, no String
/// materialization.
pub fn[K : ToRawKind] TokenInterner::intern(
  self : TokenInterner,
  kind : K,
  text : StringView,
) -> CstToken {
  let kind = kind.to_raw()
  match self.map.get(kind) {
    Some(inner) =>
      match inner.get(text) {
        Some(token) => token
        None => {
          let owned = text.to_owned()
          let token = CstToken(kind, owned)
          inner.set(token.text(), token)
          token
        }
      }
    None => {
      let owned = text.to_owned()
      let token = CstToken(kind, owned)
      let inner : @hashmap.HashMap[StringView, CstToken] = @hashmap.HashMap([])
      inner.set(token.text(), token)
      self.map.set(kind, inner)
      token
    }
  }
}

///|
/// Number of distinct (kind, text) pairs currently interned.
pub fn TokenInterner::size(self : TokenInterner) -> Int32 {
  let mut total = 0
  self.map.each(fn(_kind, inner) { total = total + inner.length() })
  total
}

///|
/// Clear all interned tokens. The TokenInterner can be reused after this call,
/// e.g. when starting a new document in a long-lived language server session.
pub fn TokenInterner::clear(self : TokenInterner) -> Unit {
  self.map.clear()
}

///|
pub impl Default for TokenInterner with fn default() {
  TokenInterner()
}

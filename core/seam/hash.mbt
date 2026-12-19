///|
const FNV_OFFSET_BASIS : Int32 = -2128831035 // 2166136261 as signed Int32

///|
const FNV_PRIME : Int32 = 16777619

///|
/// FNV-1a hash combination. Used to compute structural hashes for CstNode/CstToken.
fn combine_hash(hash : Int32, value : Int32) -> Int32 {
  let mixed = hash ^ value
  mixed * FNV_PRIME
}

///|
/// FNV-1a string hash. Used to hash CstToken text.
fn string_hash(text : StringView) -> Int32 {
  let mut hash = FNV_OFFSET_BASIS
  for i = 0; i < text.length(); i = i + 1 {
    hash = combine_hash(hash, text.code_unit_at(i).to_int())
  }
  hash
}

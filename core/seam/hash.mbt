///|
const FNV_OFFSET_BASIS : Int32 = -2128831035 // 2166136261 as signed Int32

///|
const FNV_PRIME : Int32 = 16777619

///|
/// FNV-1a hash combination. Used to compute structural hashes for CstNode/CstToken.
fn combine_hash(h : Int32, value : Int32) -> Int32 {
  let mixed = h ^ value
  mixed * FNV_PRIME
}

///|
/// FNV-1a string hash. Used to hash CstToken text.
fn string_hash(s : StringView) -> Int32 {
  let mut h = FNV_OFFSET_BASIS
  for i = 0; i < s.length(); i = i + 1 {
    h = combine_hash(h, s.code_unit_at(i).to_int())
  }
  h
}

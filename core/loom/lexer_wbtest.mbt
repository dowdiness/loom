///|
using @quickcheck {
  check,
  classify,
  int_range,
  elements,
  frequency,
  pure,
  trait Arbitrary,
  trait Shrink,
}

///|
#derive(Debug)
priv struct SpliceCase {
  arr : Array[Int32]
  start : Int32
  end : Int32
  mid : Array[Int32]
}

///|
impl Arbitrary for SpliceCase with fn arbitrary(size, rs) {
  let max_len = @cmp.minimum(size, 12)
  let elem_gen = int_range(-20, 20, inclusive=true)
  let gen = int_range(0, max_len, inclusive=true)
    .flat_map(n => elem_gen.array_with_size(n))
    .flat_map(arr => {
      let n = arr.length()
      int_range(0, n, inclusive=true).flat_map(start => {
        int_range(start, n, inclusive=true).flat_map(end => {
          int_range(0, 7, inclusive=true)
          .flat_map(m => elem_gen.array_with_size(m))
          .map(mid => { arr, start, end, mid, })
        })
      })
    })
  gen.run(size, rs)
}

///|
impl Shrink for SpliceCase with fn shrink(self) {
  let shrink_arr = Shrink::shrink(self.arr).map(arr => {
    let n = arr.length()
    {
      ..self,
      arr,
      start: @cmp.minimum(self.start, n),
      end: @cmp.minimum(self.end, n),
    }
  })
  let shrink_mid = Shrink::shrink(self.mid).map(mid => { ..self, mid, })
  shrink_arr.concat(shrink_mid)
}

///|
#derive(Debug)
priv struct SpliceDelta(Int32)

///|
impl Arbitrary for SpliceDelta with fn arbitrary(size, rs) {
  let delta = frequency([
    (1U, pure(0)),
    (2U, int_range(-10, -1, inclusive=true)),
    (2U, int_range(1, 10, inclusive=true)),
  ]).run(size, rs)
  SpliceDelta(delta)
}

///|
impl Shrink for SpliceDelta with fn shrink(self) {
  Shrink::shrink(self.0).map(d => SpliceDelta(d))
}

///|
test "property: splice_array_in_place matches reference concatenation" {
  check(
    (tc : SpliceCase) => {
      let expected = [..tc.arr[:tc.start], ..tc.mid, ..tc.arr[tc.end:]]
      let actual = tc.arr.copy()
      splice_array_in_place(actual, tc.start, tc.end, tc.mid[:])
      actual == expected
    },
    observe=tc => {
      let diff = tc.mid.length() - (tc.end - tc.start)
      let suffix_len = tc.arr.length() - tc.end
      [
        classify(tc.arr.is_empty(), "empty-arr"),
        classify(diff == 0, "same-len"),
        classify(diff > 0 && diff < suffix_len, "grow-overlapping"),
        classify(diff > 0 && diff >= suffix_len, "grow-disjoint"),
        classify(diff < 0 && tc.mid.is_empty(), "pure-deletion"),
        classify(diff < 0 && !tc.mid.is_empty(), "shrink-replace"),
        classify(suffix_len == 0, "at-end"),
      ]
    },
  )
}

///|
test "property: splice_starts_in_place shifts only suffix by delta" {
  check(
    (pair : (SpliceCase, SpliceDelta)) => {
      let (tc, SpliceDelta(delta)) = pair
      let expected = [
        ..tc.arr[:tc.start],
        ..tc.mid,
        ..[
          for v in tc.arr[tc.end:] => v + delta
        ],
      ]
      let actual = tc.arr.copy()
      splice_starts_in_place(actual, tc.start, tc.end, tc.mid[:], delta)
      actual == expected
    },
    observe=pair => {
      let (tc, SpliceDelta(delta)) = pair
      [
        classify(delta > 0, "positive-delta"),
        classify(delta < 0, "negative-delta"),
        classify(delta == 0, "zero-delta"),
        classify(tc.end < tc.arr.length(), "non-empty-suffix"),
      ]
    },
  )
}

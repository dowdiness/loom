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
  delta : Int32
}

///|
impl Arbitrary for SpliceCase with fn arbitrary(size, rs) {
  let max_len = @cmp.minimum(size, 12)
  let elem_gen = int_range(-20, 20, inclusive=true)
  let delta_gen = frequency([
    (1U, pure(0)),
    (2U, int_range(-10, -1, inclusive=true)),
    (2U, int_range(1, 10, inclusive=true)),
  ])
  let gen = int_range(0, max_len, inclusive=true)
    .flat_map(n => elem_gen.array_with_size(n))
    .flat_map(arr => {
      let n = arr.length()
      int_range(0, n, inclusive=true).flat_map(start => {
        int_range(start, n, inclusive=true).flat_map(end => {
          int_range(0, 7, inclusive=true)
          .flat_map(m => elem_gen.array_with_size(m))
          .zip_with(delta_gen, (mid, delta) => { arr, start, end, mid, delta, })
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
  let shrink_delta = Shrink::shrink(self.delta).map(delta => { ..self, delta, })
  shrink_arr.concat(shrink_mid).concat(shrink_delta)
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
    (tc : SpliceCase) => {
      let expected = [
        ..tc.arr[:tc.start],
        ..tc.mid,
        ..[
          for v in tc.arr[tc.end:] => v + tc.delta
        ],
      ]
      let actual = tc.arr.copy()
      splice_starts_in_place(actual, tc.start, tc.end, tc.mid[:], tc.delta)
      actual == expected
    },
    observe=tc => {
      [
        classify(tc.delta > 0, "positive-delta"),
        classify(tc.delta < 0, "negative-delta"),
        classify(tc.delta == 0, "zero-delta"),
        classify(tc.end < tc.arr.length(), "non-empty-suffix"),
      ]
    },
  )
}

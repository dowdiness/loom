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
impl @cqc.Arbitrary for SpliceCase with fn arbitrary(size, rs) {
  let max_len = if size < 12 { size } else { 12 }
  let arr_len = @cqc.int_range(0, max_len, inclusive=true).run(size, rs)
  let arr : Array[Int32] = []
  for _ in 0..<arr_len {
    arr.push(@cqc.int_range(-20, 20, inclusive=true).run(size, rs))
  }
  let start = @cqc.int_range(0, arr_len, inclusive=true).run(size, rs)
  let end = @cqc.int_range(start, arr_len, inclusive=true).run(size, rs)
  let mid_len = @cqc.int_range(0, 7, inclusive=true).run(size, rs)
  let mid : Array[Int32] = []
  for _ in 0..<mid_len {
    mid.push(@cqc.int_range(-20, 20, inclusive=true).run(size, rs))
  }
  let delta = @cqc.frequency([
    (1, @cqc.pure(0)),
    (2, @cqc.int_range(-10, -1, inclusive=true)),
    (2, @cqc.int_range(1, 10, inclusive=true)),
  ]).run(size, rs)
  { arr, start, end, mid, delta, }
}

///|
impl @shrink.Shrink for SpliceCase with fn shrink(self) {
  let shrunk : Array[SpliceCase] = []
  if self.arr.length() > 0 {
    let next_len = self.arr.length() - 1
    let next_arr = self.arr[:next_len].to_owned()
    let next_start = if self.start > next_len { next_len } else { self.start }
    let next_end = if self.end > next_len { next_len } else { self.end }
    shrunk.push({ ..self, arr: next_arr, start: next_start, end: next_end, })
  }
  if self.mid.length() > 0 {
    shrunk.push({ ..self, mid: self.mid[:self.mid.length() - 1].to_owned(), })
  }
  if self.delta != 0 {
    shrunk.push({ ..self, delta: 0, })
  }
  shrunk.iter()
}

///|
test "property: splice_array_in_place matches reference concatenation" {
  @qc.quick_check_fn(fn(tc : SpliceCase) {
    let expected : Array[Int32] = []
    for i in 0..<tc.start {
      expected.push(tc.arr[i])
    }
    for v in tc.mid {
      expected.push(v)
    }
    for i in tc.end..<tc.arr.length() {
      expected.push(tc.arr[i])
    }
    let actual = tc.arr.copy()
    splice_array_in_place(actual, tc.start, tc.end, tc.mid[:])
    let old_span = tc.end - tc.start
    let diff = tc.mid.length() - old_span
    let suffix_len = tc.arr.length() - tc.end
    @qc.property(actual == expected)
    |> @qc.classify(tc.arr.is_empty(), "empty-arr")
    |> @qc.classify(diff == 0, "same-len")
    |> @qc.classify(diff > 0 && diff < suffix_len, "grow-overlapping")
    |> @qc.classify(diff > 0 && diff >= suffix_len, "grow-disjoint")
    |> @qc.classify(diff < 0 && tc.mid.is_empty(), "pure-deletion")
    |> @qc.classify(diff < 0 && !tc.mid.is_empty(), "shrink-replace")
    |> @qc.classify(suffix_len == 0, "at-end")
  })
}

///|
test "property: splice_starts_in_place shifts only suffix by delta" {
  @qc.quick_check_fn(fn(tc : SpliceCase) {
    let expected : Array[Int32] = []
    for i in 0..<tc.start {
      expected.push(tc.arr[i])
    }
    for v in tc.mid {
      expected.push(v)
    }
    for i in tc.end..<tc.arr.length() {
      expected.push(tc.arr[i] + tc.delta)
    }
    let actual = tc.arr.copy()
    splice_starts_in_place(actual, tc.start, tc.end, tc.mid[:], tc.delta)
    @qc.property(actual == expected)
    |> @qc.classify(tc.delta > 0, "positive-delta")
    |> @qc.classify(tc.delta < 0, "negative-delta")
    |> @qc.classify(tc.delta == 0, "zero-delta")
    |> @qc.classify(tc.end < tc.arr.length(), "non-empty-suffix")
  })
}

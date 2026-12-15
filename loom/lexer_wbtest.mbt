///|
test "splice_array_in_place: same length replacement" {
  let arr = [1, 2, 3, 4, 5]
  splice_array_in_place(arr, 1, 3, [20, 30][:])
  assert_eq(arr, [1, 20, 30, 4, 5])
}

///|
test "splice_array_in_place: grow with overlapping suffix" {
  // Small growth where destination overlaps source suffix
  let arr = [1, 2, 3, 4, 5, 6]
  splice_array_in_place(arr, 1, 2, [20, 21, 22][:])
  assert_eq(arr, [1, 20, 21, 22, 3, 4, 5, 6])

  // Large growth where diff exceeds suffix length
  let arr2 = [1, 2, 3]
  splice_array_in_place(arr2, 1, 2, [10, 11, 12, 13, 14][:])
  assert_eq(arr2, [1, 10, 11, 12, 13, 14, 3])
}

///|
test "splice_array_in_place: grow at end and from empty" {
  let arr = [1, 2]
  splice_array_in_place(arr, 2, 2, [3, 4, 5][:])
  assert_eq(arr, [1, 2, 3, 4, 5])

  let empty : Array[Int32] = []
  splice_array_in_place(empty, 0, 0, [7, 8][:])
  assert_eq(empty, [7, 8])
}

///|
test "splice_array_in_place: shrink with suffix and deletion" {
  let arr = [1, 2, 3, 4, 5, 6]
  splice_array_in_place(arr, 1, 4, [99][:])
  assert_eq(arr, [1, 99, 5, 6])

  // Pure deletion (empty mid) with suffix
  let arr2 = [1, 2, 3, 4, 5]
  splice_array_in_place(arr2, 1, 4, [][:])
  assert_eq(arr2, [1, 5])
}

///|
test "splice_array_in_place: shrink at end and empty no-op" {
  let arr = [1, 2, 3, 4]
  splice_array_in_place(arr, 2, 4, [][:])
  assert_eq(arr, [1, 2])

  // Full clear
  splice_array_in_place(arr, 0, 2, [][:])
  assert_eq(arr, [])

  // Empty no-op at end of empty array
  splice_array_in_place(arr, 0, 0, [][:])
  assert_eq(arr, [])
}

///|
test "splice_starts_in_place: shifts only suffix by delta" {
  // Grow with positive delta
  let starts = [0, 3, 6, 10]
  splice_starts_in_place(starts, 1, 2, [3, 5, 8][:], 4)
  assert_eq(starts, [0, 3, 5, 8, 10, 14])

  // Shrink with negative delta
  let starts2 = [0, 2, 5, 9, 12]
  splice_starts_in_place(starts2, 1, 3, [2][:], -3)
  assert_eq(starts2, [0, 2, 6, 9])

  // Zero delta leaves suffix unchanged
  let starts3 = [0, 2, 5, 9]
  splice_starts_in_place(starts3, 1, 2, [2][:], 0)
  assert_eq(starts3, [0, 2, 5, 9])
}

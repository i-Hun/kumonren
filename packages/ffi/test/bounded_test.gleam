//// The bounds of the bridges that read outside data.

import ffi
import gleam/bit_array

pub fn inflate_stops_at_its_limit_test() -> Nil {
  // A gzip member of 100 000 zero bytes, about a hundred bytes long.
  let assert Ok(packed) =
    bit_array.base64_decode(
      "H4sIAAAAAAAC/+3BMQEAAADCoPVPbQ0PoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAIBXA32VEdSghgEA",
    )
  assert ffi.inflate(packed, True, 100_000) == Ok(<<0:size(800_000)>>)
  assert ffi.inflate(packed, True, 99_999) == Error(ffi.InflateTooLarge)
  assert ffi.inflate(<<1, 2, 3>>, True, 10) == Error(ffi.InflateCorrupt)
}

pub fn every_address_of_a_name_is_given_test() -> Nil {
  assert ffi.addresses("127.0.0.1") == [[127, 0, 0, 1]]
  assert ffi.addresses("::1") == [[0, 0, 0, 0, 0, 0, 0, 1]]
}

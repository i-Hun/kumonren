//// The bytes come from the examples of the protobuf documentation and from
//// the official Python library.

import gleam/list
import gleam/string
import gleeunit
import protobuf.{Bytes, Number}

pub fn main() -> Nil {
  gleeunit.main()
}

pub fn known_messages_test() -> Nil {
  assert protobuf.number(1, 150) == <<0x08, 0x96, 0x01>>
  assert protobuf.text(2, "testing")
    == <<0x12, 0x07, 0x74, 0x65, 0x73, 0x74, 0x69, 0x6e, 0x67>>
  assert protobuf.number(105, 1) == <<0xc8, 0x06, 0x01>>
  assert protobuf.flag(3, False) == <<>>
}

pub fn read_returns_what_was_written_test() -> Nil {
  let long = string.repeat("ж", 200)
  let message =
    protobuf.message([
      protobuf.texts(2, ["sh", long]),
      protobuf.number(6, 300),
      protobuf.number(6, 1_000_000_000_000),
    ])
  let assert Ok(fields) = protobuf.read(message)
  assert list.length(fields) == 4
  assert protobuf.get_number(fields, 6) == 1_000_000_000_000
  assert protobuf.get_bytes(fields, 2) == <<long:utf8>>
  assert protobuf.get_number(fields, 9) == 0
  assert protobuf.get_bytes(fields, 6) == <<>>
}

pub fn unknown_kinds_of_fields_are_kept_apart_test() -> Nil {
  let fixed = <<0x09, 1:64, 0x15, 2:32, 0x18, 7>>
  assert protobuf.read(fixed)
    == Ok([#(1, Bytes(<<1:64>>)), #(2, Bytes(<<2:32>>)), #(3, Number(7))])
}

pub fn broken_message_is_an_error_test() -> Nil {
  assert protobuf.read(<<0x12, 0x07, 0x74>>)
    == Error(protobuf.FieldCut(field: 2, bytes: 7))
  assert protobuf.read(<<0x08, 0x96>>) == Error(protobuf.NumberNotEnded)
  assert protobuf.read(<<0x0b>>)
    == Error(protobuf.UnknownKind(field: 1, kind: 3))
}

//// The protobuf wire format, the part that our gRPC messages need.
//// https://protobuf.dev/programming-guides/encoding/

import gleam/bit_array
import gleam/int
import gleam/list
import gleam/result

/// A value as the wire has it. Texts and inner messages are bytes too.
pub type Value {
  Number(Int)
  Bytes(BitArray)
}

/// The number of each field with its value. A number may come more than once.
pub type Fields =
  List(#(Int, Value))

/// Why bytes are not a message.
pub type Malformed {
  /// A number has no last byte, or more bytes than 64 bits need.
  NumberNotEnded
  /// The message ends before the value of the field does.
  FieldCut(field: Int, bytes: Int)
  /// A wire type that we do not read.
  UnknownKind(field: Int, kind: Int)
}

/// Joins fields into a message.
pub fn message(fields: List(BitArray)) -> BitArray {
  bit_array.concat(fields)
}

/// A field with a text in UTF-8.
pub fn text(field: Int, value: String) -> BitArray {
  bytes(field, bit_array.from_string(value))
}

/// A repeated field: one for each text, nothing for an empty list.
pub fn texts(field: Int, values: List(String)) -> BitArray {
  list.map(values, text(field, _)) |> message
}

/// A field with bytes, such as an inner message.
pub fn bytes(field: Int, value: BitArray) -> BitArray {
  let size = varint(bit_array.byte_size(value))
  <<{ varint(field * 8 + 2) }:bits, size:bits, value:bits>>
}

/// A field with a whole number that is not negative.
pub fn number(field: Int, value: Int) -> BitArray {
  <<{ varint(field * 8) }:bits, { varint(value) }:bits>>
}

/// `False` is the default of the format, so it takes no bytes.
pub fn flag(field: Int, value: Bool) -> BitArray {
  case value {
    True -> number(field, 1)
    False -> <<>>
  }
}

/// A field of the type `map<string, string>`.
pub fn entries(field: Int, values: List(#(String, String))) -> BitArray {
  list.map(values, fn(entry) {
    bytes(field, message([text(1, entry.0), text(2, entry.1)]))
  })
  |> message
}

fn varint(value: Int) -> BitArray {
  case value < 128 {
    True -> <<value>>
    False -> <<
      1:1,
      value:7,
      { varint(int.bitwise_shift_right(value, 7)) }:bits,
    >>
  }
}

/// All fields in the order of the message; the reader skips unknown ones.
pub fn read(message: BitArray) -> Result(Fields, Malformed) {
  read_fields(message, [])
}

fn read_fields(rest: BitArray, seen: Fields) -> Result(Fields, Malformed) {
  case rest {
    <<>> -> Ok(list.reverse(seen))
    _ -> {
      use #(tag, rest) <- result.try(read_varint(rest, 0, 0))
      let field = tag / 8
      case tag % 8 {
        0 -> {
          use #(value, rest) <- result.try(read_varint(rest, 0, 0))
          read_fields(rest, [#(field, Number(value)), ..seen])
        }
        1 -> take(rest, 8, field, seen)
        2 -> {
          use #(size, rest) <- result.try(read_varint(rest, 0, 0))
          take(rest, size, field, seen)
        }
        5 -> take(rest, 4, field, seen)
        kind -> Error(UnknownKind(field:, kind:))
      }
    }
  }
}

fn take(
  rest: BitArray,
  size: Int,
  field: Int,
  seen: Fields,
) -> Result(Fields, Malformed) {
  case rest {
    <<value:bytes-size(size), rest:bits>> ->
      read_fields(rest, [#(field, Bytes(value)), ..seen])
    _ -> Error(FieldCut(field:, bytes: size))
  }
}

fn read_varint(
  rest: BitArray,
  shift: Int,
  sum: Int,
) -> Result(#(Int, BitArray), Malformed) {
  case rest {
    <<more:1, part:7, rest:bits>> if shift < 70 -> {
      let sum = sum + int.bitwise_shift_left(part, shift)
      case more {
        0 -> Ok(#(sum, rest))
        _ -> read_varint(rest, shift + 7, sum)
      }
    }
    _ -> Error(NumberNotEnded)
  }
}

/// The last value of a field wins, as the format says.
pub fn get_number(fields: Fields, field: Int) -> Int {
  case list.key_find(list.reverse(fields), field) {
    Ok(Number(value)) -> value
    Ok(Bytes(_)) | Error(Nil) -> 0
  }
}

/// All values of a repeated field, in the order of the message.
pub fn get_all(fields: Fields, field: Int) -> List(BitArray) {
  list.filter_map(fields, fn(entry) {
    case entry {
      #(number, Bytes(value)) if number == field -> Ok(value)
      #(_, Bytes(_)) | #(_, Number(_)) -> Error(Nil)
    }
  })
}

/// The last value of a field wins, as the format says. An absent field is
/// empty.
pub fn get_bytes(fields: Fields, field: Int) -> BitArray {
  case list.key_find(list.reverse(fields), field) {
    Ok(Bytes(value)) -> value
    Ok(Number(_)) | Error(Nil) -> <<>>
  }
}

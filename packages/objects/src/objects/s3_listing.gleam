//// The ListObjectsV2 query and the fields we use from its XML reply.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/uri
import objects/domain
import objects/ports.{type Failure, type Page}

const list_query = "list-type=2&max-keys=1000"

type InvalidXml {
  InvalidXml
}

pub fn query(directory: String, after: String) -> String {
  case directory, after {
    "", "" -> list_query
    "", _ -> list_query <> "&start-after=" <> after
    _, _ -> {
      let cursor = case after {
        "" -> ""
        _ -> "continuation-token=" <> encode_token(after) <> "&"
      }
      // Encode even foreign keys so that they cannot invalidate the XML.
      cursor
      <> "delimiter=%2F&encoding-type=url&"
      <> list_query
      <> "&prefix="
      <> uri.percent_encode(directory)
    }
  }
}

fn encode_token(token: String) -> String {
  // The general URI encoder leaves some reserved characters unescaped.
  list.fold(
    [
      #("!", "%21"),
      #("$", "%24"),
      #("'", "%27"),
      #("(", "%28"),
      #(")", "%29"),
      #("*", "%2A"),
      #("+", "%2B"),
    ],
    uri.percent_encode(token),
    fn(encoded, pair) { string.replace(encoded, pair.0, pair.1) },
  )
}

pub fn page(directory: String, text: String) -> Result(Page, Failure) {
  case directory {
    "" -> Ok(ports.RootPage(keys(text, Some)))
    _ ->
      scoped_page(directory, text)
      |> result.replace_error(ports.Defect("S3: invalid listing pagination"))
  }
}

fn scoped_page(directory: String, text: String) -> Result(Page, InvalidXml) {
  use marker <- result.try(field(text, "<IsTruncated>", "</IsTruncated>"))
  use cursor <- result.map(case string.trim(marker) {
    "false" -> Ok(None)
    "true" -> {
      use value <- result.try(field(
        text,
        "<NextContinuationToken>",
        "</NextContinuationToken>",
      ))
      use <- bool.guard(value == "", Error(InvalidXml))
      xml_value(value) |> result.map(Some)
    }
    _ -> Error(InvalidXml)
  })
  let prefix_length = string.length(directory)
  let names =
    keys(text, fn(encoded) {
      use key <- option.then(uri.percent_decode(encoded) |> option.from_result)
      use <- bool.guard(!string.starts_with(key, directory), None)
      let name = string.drop_start(key, prefix_length)
      case domain.is_name(name) {
        True -> Some(name)
        False -> None
      }
    })
  ports.ScopedPage(names, cursor)
}

fn keys(text: String, name: fn(String) -> Option(String)) -> List(String) {
  use part <- list.filter_map(string.split(text, "<Key>") |> list.drop(1))
  use #(key, _) <- result.try(string.split_once(part, "</Key>"))
  name(key) |> option.to_result(Nil)
}

fn field(
  text: String,
  start: String,
  end: String,
) -> Result(String, InvalidXml) {
  use #(_, rest) <- result.try(
    string.split_once(text, start) |> result.replace_error(InvalidXml),
  )
  use #(value, _) <- result.map(
    string.split_once(rest, end) |> result.replace_error(InvalidXml),
  )
  value
}

// A continuation token is opaque, not a URL-encoded key. Undo XML escaping
// once, before the next request applies URI escaping.
fn xml_value(text: String) -> Result(String, InvalidXml) {
  case string.split(text, "&") {
    [first, ..rest] -> {
      use fragments <- result.map(
        list.try_map(rest, fn(part) {
          use #(entity, tail) <- result.try(
            string.split_once(part, ";") |> result.replace_error(InvalidXml),
          )
          use character <- result.map(xml_entity(entity))
          character <> tail
        }),
      )
      string.concat([first, ..fragments])
    }
    [] -> Ok(text)
  }
}

fn xml_entity(entity: String) -> Result(String, InvalidXml) {
  case entity {
    "amp" -> Ok("&")
    "lt" -> Ok("<")
    "gt" -> Ok(">")
    "apos" -> Ok("'")
    "quot" -> Ok("\"")
    "#x" <> digits -> xml_codepoint(digits, 16)
    "#" <> digits -> xml_codepoint(digits, 10)
    _ -> Error(InvalidXml)
  }
}

fn xml_codepoint(digits: String, base: Int) -> Result(String, InvalidXml) {
  use value <- result.try(
    int.base_parse(digits, base) |> result.replace_error(InvalidXml),
  )
  use point <- result.map(
    string.utf_codepoint(value) |> result.replace_error(InvalidXml),
  )
  string.from_utf_codepoints([point])
}

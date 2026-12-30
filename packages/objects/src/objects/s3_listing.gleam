//// The ListObjectsV2 query and the fields we use from its XML reply.

import ffi
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/uri
import objects/domain
import objects/ports.{type Failure, type Page}

const list_query = "encoding-type=url&list-type=2&max-keys=1000"

pub fn query(directory: String, after: String) -> String {
  let cursor = case after {
    "" -> ""
    _ -> "continuation-token=" <> encode_token(after) <> "&"
  }
  // Encode even foreign keys so that they cannot invalidate the XML.
  cursor
  <> case directory {
    "" -> list_query
    _ ->
      "delimiter=%2F&"
      <> list_query
      <> "&prefix="
      <> uri.percent_encode(directory)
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

type Node {
  Element(name: String, children: List(Node))
  Text(value: String)
}

type Frame =
  #(String, List(Node))

type XmlFailure {
  InvalidXml
}

pub fn page(
  directory: String,
  after: String,
  text: String,
) -> Result(Page, Failure) {
  parse(directory, after, text)
  |> result.replace_error(ports.Defect("S3: invalid listing pagination"))
}

fn parse(
  directory: String,
  after: String,
  text: String,
) -> Result(Page, XmlFailure) {
  let prefix_length = string.length(directory)
  use nodes <- result.try(document(text))
  use <- bool.guard(!only_elements(nodes), Error(InvalidXml))
  use _ <- result.try(check_scope(nodes, directory, after))
  use marker <- result.try(value(nodes, "IsTruncated"))
  use next <- result.try(case marker, elements(nodes, "NextContinuationToken") {
    "false", [] -> Ok(None)
    "true", [children] -> {
      use token <- result.try(text_value(children))
      use <- bool.guard(string.trim(token) == "", Error(InvalidXml))
      Ok(Some(token))
    }
    _, _ -> Error(InvalidXml)
  })
  use <- bool.guard(elements(nodes, "Key") != [], Error(InvalidXml))
  let records = elements(nodes, "Contents")
  use _ <- result.try(check_count(nodes, records))
  use names <- result.map(
    list.try_fold(records, [], fn(names, children) {
      use <- bool.guard(!only_elements(children), Error(InvalidXml))
      use encoded <- result.try(value(children, "Key"))
      use key <- result.try(
        uri.percent_decode(encoded) |> result.replace_error(InvalidXml),
      )
      use <- bool.guard(key == "", Error(InvalidXml))
      use <- bool.guard(!string.starts_with(key, directory), Ok(names))
      let name = string.drop_start(key, prefix_length)
      case domain.is_name(name) {
        True -> Ok([name, ..names])
        False -> Ok(names)
      }
    }),
  )
  ports.Page(names: list.reverse(names), next:)
}

fn check_scope(
  nodes: List(Node),
  directory: String,
  after: String,
) -> Result(Nil, XmlFailure) {
  // Only the prefix uses the declared URL encoding; the incoming token is opaque.
  use _ <- result.try(check_echo(nodes, "ContinuationToken", after, Ok))
  check_echo(nodes, "Prefix", directory, fn(prefix) {
    case elements(nodes, "EncodingType") {
      [] -> Ok(prefix)
      [children] -> {
        use encoding <- result.try(text_value(children))
        use <- bool.guard(encoding != "url", Error(InvalidXml))
        uri.percent_decode(prefix) |> result.replace_error(InvalidXml)
      }
      _ -> Error(InvalidXml)
    }
  })
}

fn check_echo(
  nodes: List(Node),
  name: String,
  expected: String,
  decode: fn(String) -> Result(String, XmlFailure),
) -> Result(Nil, XmlFailure) {
  case elements(nodes, name) {
    [] -> Ok(Nil)
    [children] -> {
      use echoed <- result.try(text_value(children) |> result.try(decode))
      use <- bool.guard(echoed != expected, Error(InvalidXml))
      Ok(Nil)
    }
    _ -> Error(InvalidXml)
  }
}

fn check_count(
  nodes: List(Node),
  records: List(List(Node)),
) -> Result(Nil, XmlFailure) {
  case elements(nodes, "KeyCount") {
    [] -> Ok(Nil)
    [children] -> {
      use count <- result.try(text_value(children))
      let groups = elements(nodes, "CommonPrefixes")
      case int.parse(count) == Ok(list.length(records) + list.length(groups)) {
        True -> Ok(Nil)
        False -> Error(InvalidXml)
      }
    }
    _ -> Error(InvalidXml)
  }
}

fn document(text: String) -> Result(List(Node), XmlFailure) {
  use parsed <- result.try(
    ffi.fold_xml(
      text,
      [#("", [])],
      fn(stack, tag) { [#(tag, []), ..stack] },
      add_text,
      close_element,
    )
    |> result.replace_error(InvalidXml),
  )
  case parsed {
    [#("", [Element("ListBucketResult", children)])] -> Ok(children)
    _ -> Error(InvalidXml)
  }
}

fn add_text(stack: List(Frame), value: String) -> List(Frame) {
  case stack {
    [#(tag, children), ..rest] -> [#(tag, [Text(value), ..children]), ..rest]
    [] -> []
  }
}

fn close_element(stack: List(Frame)) -> List(Frame) {
  case stack {
    [#(tag, children), #(outer, siblings), ..rest] -> [
      #(outer, [Element(tag, list.reverse(children)), ..siblings]),
      ..rest
    ]
    _ -> []
  }
}

fn only_elements(nodes: List(Node)) -> Bool {
  use node <- list.all(nodes)
  case node {
    Element(_, _) -> True
    Text(value) -> string.trim(value) == ""
  }
}

fn elements(nodes: List(Node), name: String) -> List(List(Node)) {
  use node <- list.filter_map(nodes)
  case node {
    Element(tag, children) if tag == name -> Ok(children)
    Element(_, _) | Text(_) -> Error(InvalidXml)
  }
}

fn value(nodes: List(Node), name: String) -> Result(String, XmlFailure) {
  case elements(nodes, name) {
    [children] -> text_value(children)
    _ -> Error(InvalidXml)
  }
}

fn text_value(nodes: List(Node)) -> Result(String, XmlFailure) {
  use fragments <- result.map(
    list.try_map(nodes, fn(node) {
      case node {
        Text(value) -> Ok(value)
        Element(_, _) -> Error(InvalidXml)
      }
    }),
  )
  string.concat(fragments)
}

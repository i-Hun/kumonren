//// Reads `docs/openapi.json` and compares answers of the router with it. The
//// validator knows only the keywords that the document uses, and fails on any
//// other, so that nothing in the document is silently unchecked.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic
import gleam/dynamic/decode
import gleam/float
import gleam/http.{type Method}
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/context.{type Context}
import hub/router
import simplifile
import wisp.{type Request}
import wisp/simulate

pub type Value {
  Object(Dict(String, Value))
  Array(List(Value))
  Text(String)
  Integer(Int)
  Number(Float)
  Flag(Bool)
  Null
}

// The document is large, so this asks for the type first and does not try one
// decoder after another.
fn value() -> decode.Decoder(Value) {
  use <- decode.recursive
  use data <- decode.then(decode.dynamic)
  case dynamic.classify(data) {
    "Dict" -> decode.dict(decode.string, value()) |> decode.map(Object)
    "List" -> decode.list(value()) |> decode.map(Array)
    "String" -> decode.string |> decode.map(Text)
    "Int" -> decode.int |> decode.map(Integer)
    "Float" -> decode.float |> decode.map(Number)
    "Bool" -> decode.bool |> decode.map(Flag)
    _ ->
      decode.optional(decode.failure(Null, "Value"))
      |> decode.map(fn(_) { Null })
  }
}

pub fn parse(text: String) -> Value {
  let assert Ok(parsed) = json.parse(text, value())
  parsed
}

pub fn document() -> Value {
  let assert Ok(text) = simplifile.read("../../docs/openapi.json")
  parse(text)
}

pub fn get(node: Value, path: List(String)) -> Option(Value) {
  case path {
    [] -> Some(node)
    [key, ..rest] -> {
      use fields <- option.then(object(node))
      use found <- option.then(dict.get(fields, key) |> option.from_result)
      get(found, rest)
    }
  }
}

fn object(node: Value) -> Option(Dict(String, Value)) {
  case node {
    Object(found) -> Some(found)
    Array(_) | Text(_) | Integer(_) | Number(_) | Flag(_) | Null -> None
  }
}

pub fn items(node: Value) -> Option(List(Value)) {
  case node {
    Array(found) -> Some(found)
    Object(_) | Text(_) | Integer(_) | Number(_) | Flag(_) | Null -> None
  }
}

fn text(node: Value) -> Option(String) {
  case node {
    Text(found) -> Some(found)
    Object(_) | Array(_) | Integer(_) | Number(_) | Flag(_) | Null -> None
  }
}

pub fn at(node: Value, path: List(String)) -> Value {
  case get(node, path) {
    Some(found) -> found
    None -> panic as { "not in the value: " <> string.join(path, " ") }
  }
}

pub fn fields(node: Value) -> List(#(String, Value)) {
  let assert Object(found) = node
  dict.to_list(found)
}

pub fn texts(node: Value) -> List(String) {
  let assert Array(items) = node
  list.map(items, fn(item) {
    let assert Text(text) = item
    text
  })
}

pub fn number(node: Value) -> Int {
  let assert Integer(found) = node
  found
}

/// Follows `$ref` to the part of the document that it names.
pub fn resolve(doc: Value, node: Value) -> Value {
  case get(node, ["$ref"]) |> option.then(text) {
    Some("#/" <> path) -> resolve(doc, at(doc, string.split(path, "/")))
    Some(_) | None -> node
  }
}

/// What in `data` does not fit `schema`. Empty when it fits.
pub fn errors(doc: Value, schema: Value, data: Value) -> List(String) {
  let schema = resolve(doc, schema)
  list.flat_map(fields(schema), fn(keyword) {
    case keyword.0 {
      "type" -> has_type(keyword.1, data)
      "enum" -> {
        let assert Array(allowed) = keyword.1
        use <- bool.guard(list.contains(allowed, data), [])
        ["not in enum: " <> show(data)]
      }
      "required" ->
        case object(data) {
          Some(given) ->
            list.flat_map(texts(keyword.1), fn(name) {
              use <- bool.guard(dict.has_key(given, name), [])
              ["missing: " <> name]
            })
          None -> []
        }
      // A client has to expect more fields, but the hub gives only these.
      "properties" ->
        case object(data) {
          Some(given) ->
            list.flat_map(dict.to_list(given), fn(field) {
              case get(keyword.1, [field.0]) {
                Some(property) ->
                  errors(doc, property, field.1)
                  |> list.map(fn(error) { field.0 <> ": " <> error })
                None -> ["undeclared: " <> field.0]
              }
            })
          None -> []
        }
      "additionalProperties" -> {
        assert keyword.1 == Flag(False)
        []
      }
      "items" ->
        case items(data) {
          Some(items) -> list.flat_map(items, errors(doc, keyword.1, _))
          None -> []
        }
      "oneOf" -> {
        let assert Array(choices) = keyword.1
        let fitting =
          list.count(choices, fn(choice) { errors(doc, choice, data) == [] })
        use <- bool.guard(fitting == 1, [])
        ["fits not exactly one choice: " <> show(data)]
      }
      "minLength" ->
        case text(data) {
          Some(text) -> {
            use <- bool.guard(string.length(text) >= number(keyword.1), [])
            ["too short"]
          }
          None -> []
        }
      "maxLength" ->
        case text(data) {
          Some(text) -> {
            use <- bool.guard(string.length(text) <= number(keyword.1), [])
            ["too long"]
          }
          None -> []
        }
      "description" | "pattern" -> []
      other -> ["unknown keyword: " <> other]
    }
  })
}

fn show(data: Value) -> String {
  case data {
    Text(text) -> text
    Integer(found) -> int.to_string(found)
    Number(found) -> float.to_string(found)
    Object(_) | Array(_) | Flag(_) | Null -> string.inspect(data)
  }
}

fn has_type(expected: Value, data: Value) -> List(String) {
  let fits = case expected {
    Text(name) ->
      case data {
        Object(_) -> name == "object"
        Array(_) -> name == "array"
        Text(_) -> name == "string"
        Integer(_) -> name == "integer" || name == "number"
        Flag(_) -> name == "boolean"
        Null -> name == "null"
        Number(_) -> name == "number"
      }
    Array(any) -> list.any(any, fn(one) { has_type(one, data) == [] })
    Object(_) | Integer(_) | Number(_) | Flag(_) | Null -> False
  }
  use <- bool.guard(fits, [])
  ["wrong type: " <> show(data)]
}

/// One operation: its document, method and path template. It holds the document
/// so that a test with many answers reads the file once.
pub type Operation {
  Operation(doc: Value, method: Method, path: String)
}

/// Reads the document for one operation.
pub fn documented(method: Method, path: String) -> Operation {
  Operation(document(), method, path)
}

pub fn description(of: Operation) -> Value {
  let method = string.lowercase(http.method_to_string(of.method))
  at(of.doc, ["paths", of.path, method])
}

pub fn documented_statuses(of: Operation) -> List(Int) {
  fields(at(description(of), ["responses"]))
  |> list.map(fn(response) {
    let assert Ok(status) = int.parse(response.0)
    status
  })
  |> list.sort(int.compare)
}

/// Sends the request through the router and checks the answer.
pub fn call(
  context: Context,
  of: Operation,
  request: Request,
) -> #(Int, String) {
  let answer = router.handle(request, context)
  check_answer(
    of,
    answer.status,
    response.get_header(answer, "content-type") |> option.from_result,
    simulate.read_body(answer),
  )
}

/// The status must be listed for the operation, and the body must fit the
/// schema of its content type. A status without content has an empty body.
pub fn check_answer(
  of: Operation,
  status: Int,
  content_type: Option(String),
  body: String,
) -> #(Int, String) {
  let name = of.path <> " " <> int.to_string(status) <> " " <> body <> ": "
  let listed = get(description(of), ["responses", int.to_string(status)])
  let assert Some(listed) = listed as { name <> "status is not documented" }
  case get(resolve(of.doc, listed), ["content"]) {
    None -> {
      assert body == "" as { name <> "no body is documented" }
    }
    Some(content) -> check_content(of.doc, content, content_type, body, name)
  }
  #(status, body)
}

fn check_content(
  doc: Value,
  content: Value,
  content_type: Option(String),
  body: String,
  name: String,
) -> Nil {
  let assert Some(content_type) = content_type
  let content_type = case string.split_once(content_type, ";") {
    Ok(#(plain, _)) -> plain
    Error(Nil) -> content_type
  }
  let assert Some(media) = get(content, [content_type])
    as { name <> "content type is not documented: " <> content_type }
  let data = case content_type {
    "application/json" -> parse(body)
    _ -> Text(body)
  }
  let found = errors(doc, at(media, ["schema"]), data)
  assert found == [] as { name <> string.join(found, ", ") }
  Nil
}

/// Every operation that the document describes.
pub fn documented_operations(doc: Value) -> List(Operation) {
  use path <- list.flat_map(fields(at(doc, ["paths"])))
  use method <- list.map(fields(path.1))
  let assert Ok(found) = http.parse_method(string.uppercase(method.0))
  Operation(doc, found, path.0)
}

/// The parameters in the path template.
pub fn placeholders(path: String) -> List(String) {
  string.split(path, "/")
  |> list.filter_map(fn(segment) {
    case segment {
      "{" <> rest -> Ok(string.drop_end(rest, 1))
      _ -> Error(Nil)
    }
  })
}

/// Whether the operation is promised to programs. Without the mark it is internal.
pub fn is_stable(of: Operation) -> Bool {
  case get(description(of), ["x-stability"]) {
    Some(mark) -> {
      assert mark == Text("stable") as of.path
      True
    }
    None -> False
  }
}

/// The schemas of objects with named fields in this part of the document, each
/// with whether it refuses any other field.
pub fn objects(node: Value) -> List(#(Value, Bool)) {
  case node {
    Object(found) -> {
      let closed = dict.get(found, "additionalProperties") == Ok(Flag(False))
      let inside = list.flat_map(dict.values(found), objects)
      case dict.has_key(found, "properties") {
        True -> [#(node, closed), ..inside]
        False -> inside
      }
    }
    Array(items) -> list.flat_map(items, objects)
    Text(_) | Integer(_) | Number(_) | Flag(_) | Null -> []
  }
}

/// The named parts that this one refers to, also through each other, added to
/// those that are `seen`.
pub fn references(doc: Value, node: Value, seen: List(String)) -> List(String) {
  case node {
    Object(found) -> {
      let seen = case dict.get(found, "$ref") {
        Ok(Text(name)) ->
          case list.contains(seen, name) {
            True -> seen
            False -> references(doc, resolve(doc, node), [name, ..seen])
          }
        Ok(Object(_))
        | Ok(Array(_))
        | Ok(Integer(_))
        | Ok(Number(_))
        | Ok(Flag(_))
        | Ok(Null)
        | Error(Nil) -> seen
      }
      list.fold(dict.values(found), seen, fn(seen, node) {
        references(doc, node, seen)
      })
    }
    Array(items) ->
      list.fold(items, seen, fn(seen, node) { references(doc, node, seen) })
    Text(_) | Integer(_) | Number(_) | Flag(_) | Null -> seen
  }
}

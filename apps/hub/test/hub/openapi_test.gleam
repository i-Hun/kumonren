//// `docs/openapi.json` against the server: the same routes, and for every
//// operation each documented status, seen through the router on PostgreSQL.

import gleam/http.{Post}
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/order
import gleam/string
import hub/openapi.{type Operation, Operation}
import hub/public_api
import hub/support

pub fn the_document_has_exactly_the_routes_of_the_router_test() -> Nil {
  let served =
    list.map(public_api.routes(), fn(route) {
      #(
        string.lowercase(http.method_to_string(route.method)),
        "/api/v1/" <> string.join(route.path, "/"),
      )
    })
  let described =
    openapi.fields(openapi.at(openapi.document(), ["paths"]))
    |> list.flat_map(fn(path) {
      list.map(openapi.fields(path.1), fn(method) { #(method.0, path.0) })
    })
  assert list.sort(served, by_text) == list.sort(described, by_text)
}

fn by_text(a: #(String, String), b: #(String, String)) -> order.Order {
  string.compare(a.1 <> a.0, b.1 <> b.0)
}

pub fn every_operation_declares_the_parameters_of_its_path_test() -> Nil {
  let doc = openapi.document()
  use route <- list.each(public_api.routes())
  let path = "/api/v1/" <> string.join(route.path, "/")
  let operation = openapi.description(Operation(doc, route.method, path))
  let declared =
    openapi.get(operation, ["parameters"])
    |> option.then(openapi.items)
    |> option.unwrap([])
    |> list.filter_map(fn(parameter) {
      let parameter = openapi.resolve(doc, parameter)
      case openapi.at(parameter, ["in"]) == openapi.Text("path") {
        True -> {
          let assert openapi.Text(name) = openapi.at(parameter, ["name"])
          Ok(name)
        }
        False -> Error(Nil)
      }
    })
  assert declared == openapi.placeholders(path)
}

pub fn every_object_of_an_answer_is_closed_test() -> Nil {
  let doc = openapi.document()
  let answers =
    openapi.fields(openapi.at(doc, ["paths"]))
    |> list.flat_map(fn(path) { openapi.fields(path.1) })
    |> list.map(fn(method) { openapi.at(method.1, ["responses"]) })
  assert list.flat_map(
      [
        openapi.at(doc, ["components", "responses"]),
        openapi.at(doc, ["components", "schemas"]),
        ..answers
      ],
      openapi.open_objects,
    )
    == []
}

pub fn the_validator_refuses_what_does_not_fit_test() -> Nil {
  let schema =
    openapi.parse(
      "{\"type\":\"object\",\"required\":[\"a\"],\"additionalProperties\":false,
        \"properties\":{\"a\":{\"type\":\"integer\"}}}",
    )
  let errors = fn(data) {
    openapi.errors(openapi.Null, schema, openapi.parse(data))
  }
  assert errors("{\"a\":1}") == []
  assert errors("{}") == ["missing: a"]
  assert errors("{\"a\":\"1\"}") == ["a: wrong type: 1"]
  assert errors("{\"a\":1,\"b\":2}") == ["undeclared: b"]
  assert openapi.errors(
      openapi.Null,
      openapi.parse("{\"minimum\":1}"),
      openapi.Integer(0),
    )
    == ["unknown keyword: minimum"]
}

/// The limits that the document states are the limits of the server.
pub fn the_stated_limits_are_those_of_the_server_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let doc = openapi.document()
  let body = openapi.at(openapi.description(send_message(doc)), ["requestBody"])
  let schema = openapi.at(body, ["content", "application/json", "schema"])
  let limit =
    openapi.number(openapi.at(schema, ["properties", "text", "maxLength"]))
  let bytes = openapi.number(openapi.at(body, ["x-max-body-bytes"]))
  let send = fn(name, key, text) {
    support.send(
      context,
      support.post(
        "/api/v1/sessions/" <> name <> "/messages",
        support.access_token,
        key,
        [#("text", json.string(text))],
      ),
    ).0
  }
  let id_limit =
    openapi.number(
      openapi.at(doc, [
        "components", "parameters", "Name", "schema", "maxLength",
      ]),
    )
  let long = fn(length) {
    string.pad_end(support.fresh("s"), to: length, with: "x")
  }
  assert send(long(id_limit), long(id_limit), string.repeat("a", limit)) == 202
  assert send(long(id_limit + 1), "r-1", "a") == 422
  assert send(long(20), long(id_limit + 1), "a") == 422
  assert send(long(20), "r-1", string.repeat("a", limit + 1)) == 422
  assert send(long(20), "r-1", string.repeat("a", bytes)) == 413
}

fn send_message(doc: openapi.Value) -> Operation {
  Operation(doc, Post, "/api/v1/sessions/{name}/messages")
}

//// What a text of a server may say.

import gleam/option.{None}
import gleam/string
import mcp_hub
import mcp_hub/catalog_store/handler
import mcp_hub/catalog_support
import mcp_hub/support

const not_plain = "url is not a plain HTTP address"

fn publish(name: String, body: String) -> Result(Nil, handler.Refusal) {
  handler.validate(handler.Command("installation", name, body, None, "ada"))
}

pub fn a_text_is_checked_before_it_is_published_test() -> Nil {
  assert publish("crm", catalog_support.crm) == Ok(Nil)
  let problem = fn(from, to) {
    let outcome = publish("crm", string.replace(catalog_support.crm, from, to))
    case outcome {
      Error(handler.InvalidServer(problem:)) -> problem
      Ok(Nil)
      | Error(handler.InvalidServerName)
      | Error(handler.NameTaken)
      | Error(handler.Store(_)) -> "not refused: " <> string.inspect(outcome)
    }
  }
  assert problem("https://crm.example/mcp", "file:///etc/passwd") == not_plain
  assert problem("https://crm", "https://key:secret@crm") == not_plain
  assert problem("2026-07-28", "2024-11-05")
    == "protocol: expected 2026-07-28 or 2025-11-25, found String"
  assert problem("\"ask\"", "\"never\"")
    == "tools.1.mode: expected allow, ask or ask_alone, found String"
  let address = problem("https://crm.example/mcp", _)
  // The gateway puts its own environment in the place of a name after `$`.
  assert address("https://crm.example/$SECRET") == not_plain
  assert address("https://${HOST}/mcp") == not_plain
  // With these it refuses every call to every server, or is told another way.
  assert address("http://unix:8080/mcp") == not_plain
  // It leaves the `Host` header to the client here.
  assert address("http://10.0.0.7/mcp") == not_plain
  assert address("https://h%2ex/mcp") == not_plain
  assert address("https://crm.example/" <> string.repeat("a", 1024))
    == not_plain
  // It would send to another address than the one that stands here.
  assert address("https://crm.example:70000/mcp") == not_plain
  assert address("https://crm.example:0/mcp") == not_plain
  assert address("https://crm.example/mcp?tenant=1") == not_plain
  assert address("https://crm.example/mcp#a") == not_plain
  assert address("http://key@crm.example/mcp") == not_plain
  assert address("https:///mcp") == not_plain
  assert problem("Customers and deals", string.repeat("d", 500_000))
    == "the text is longer than 500 KB"
  // No mode has no default.
  assert problem(",\n      \"mode\": \"ask\"", "")
    == "tools.1.mode: expected Field, found Nothing"
  // Nobody may share a key by mistake.
  assert problem("\"key\": \"shared\",", "")
    == "key: expected Field, found Nothing"
  assert problem("\"shared\"", "\"mine\"")
    == "key: expected shared or the client of a provider, found String"
  let client = fn(from, to) {
    let personal = catalog_support.personal(catalog_support.crm)
    let assert Error(handler.InvalidServer(problem:)) =
      publish("crm", string.replace(personal, from, to))
    problem
  }
  assert client("\"scope\": \"mcp\"", "\"scopes\": []")
    == "key.scope: expected Field, found Nothing"
  let bad_client = "key: an address without HTTPS or no client_id"
  assert client("https://login.example/token", "http://login.example/token")
    == bad_client
  assert client("https://login.example/auth", "http://login.example/auth")
    == bad_client
  assert client("\"kumonren\"", "\"\"") == bad_client
  // Nobody may forget to say what the model sees of an answer.
  assert problem("\"output_schema\": {\"type\": \"string\"},", "")
    == "tools.1.output_schema: expected Field, found Nothing"
  assert problem("{\"type\": \"string\"}", "{\"$ref\": \"#/a\"}")
    == "tools.1.output_schema: expected a schema without \"$ref\", found Dict"
  let ask = problem("\"mode\": \"ask\"", _)
  assert ask("\"mode\": \"ask\", \"opens\": \"url\"")
    == "tool delete_customer: opens is not a property of its input_schema"
  assert ask("\"mode\": \"ask\", \"turn_limit\": 0")
    == "tool delete_customer: turn_limit is not above 0"
  assert problem("delete_customer", "find_customer")
    == "tool find_customer: it is there twice"
  assert problem("delete_customer", "delete customer")
    == "tool delete customer: its name is not allowed"
  assert problem("Deletes a customer for good", "")
    == "tool delete_customer: description is empty"
  assert problem("Customers and deals", "") == "description is empty"
  assert problem("}", "") == "not JSON"
}

pub fn a_plain_address_is_published_test() -> Nil {
  let with = fn(url) {
    publish(
      "crm",
      string.replace(catalog_support.crm, "https://crm.example/mcp", url),
    )
  }
  let published = Ok(Nil)
  assert with("http://mail:8080/mcp") == published
  assert with("http://node7.example/v1/mcp_server") == published
  assert with("https://crm.example") == published
}

pub fn an_unavailable_database_is_not_a_refused_text_test() -> Nil {
  use database <- support.with_unavailable_database
  let store = mcp_hub.catalog(database)
  assert mcp_hub.publish_server(
      store,
      "installation",
      "crm",
      catalog_support.crm,
      "ada",
    )
    == Error(mcp_hub.CatalogUnavailable)
}

pub fn a_server_name_is_one_that_the_gateway_takes_test() -> Nil {
  assert publish("Crm", catalog_support.crm) == Error(handler.InvalidServerName)
  assert publish("crm_eu", catalog_support.crm)
    == Error(handler.InvalidServerName)
  assert publish("crm-2", catalog_support.crm) == Ok(Nil)
  assert handler.validate(handler.Command(
      "",
      "crm",
      catalog_support.crm,
      None,
      "ada",
    ))
    == Error(handler.InvalidServer("scope is empty"))
}

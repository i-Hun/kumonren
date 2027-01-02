//// An administrator adds a provider in the web and people work with its models.

import audit
import exception
import gleam/dynamic/decode
import gleam/erlang/process
import gleam/http.{Delete, Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/action_log_support as log
import hub/api_session_support.{type Browser}
import hub/context.{type Context, Context}
import hub/first_administrator
import hub/model_setting
import hub/model_setting_test
import hub/provider_support as fixture
import hub/reseal
import hub/support
import hub/web_providers
import mcp_hub
import mcp_vault
import model_providers
import models
import pog
import rights
import storage
import usage

const secret = "ssssssssssssssssssssssssssssssss"

type World {
  World(
    database: pog.Connection,
    context: Context,
    admin: Browser,
    id: String,
    /// A provider of this test alone.
    name: String,
    path: String,
  )
}

fn world(gateway: Option(String), run: fn(World) -> Nil) -> Nil {
  use database <- support.with_database
  // The hub asks its own model through this one, which nobody uses here.
  let none = models.provider(fn(_) { panic as "the model of the operator" })
  let context = support.hub(database, Some(none))
  let #(context, admin, id) = api_session_support.company(context, "Admin")
  let context = fixture.hub(context, secret, gateway)
  // Also after a failed assertion, or no other test could name one.
  use <- exception.defer(fn() {
    let store = rights.postgres(database)
    let _ = rights.remove_person(store, member: id, by: "installation")
  })
  let assert Ok(Nil) = first_administrator.appoint(database, id)
  let name = support.fresh("p")
  use <- fixture.cleaned(database, name)
  let path = "/api/v1/model-providers/" <> name
  run(World(database:, context:, admin:, id:, name:, path:))
}

fn put(world: World, body: json.Json) -> #(Int, String) {
  fixture.change(world.admin, Put, world.path, body)
  |> support.send(world.context, _)
}

fn get(world: World, path: String) -> String {
  let assert #(200, body) =
    api_session_support.ask(world.admin, Get, path)
    |> support.send(world.context, _)
  body
}

/// The revision in the answer to a change that was stored.
fn revision(answer: #(Int, String)) -> Int {
  let assert #(200, body) = answer
  let assert Ok(found) = json.parse(body, decode.at(["revision"], decode.int))
  found
}

fn invalid(field: String) -> #(Int, String) {
  #(422, "{\"error\":\"invalid\",\"field\":\"" <> field <> "\"}")
}

pub fn people_use_a_model_that_was_added_in_the_web_test() -> Nil {
  use world <- world(None)
  let asked = process.new_subject()
  let address = fixture.serve(asked)
  let model = world.name <> "/m-web"
  let before = log.mark(world.database)
  let _ = revision(put(world, fixture.openai(address, [])))

  // The list says how it stands and never the key.
  let shown = get(world, "/api/v1/model-providers")
  assert string.contains(shown, "\"shown_as\":\"" <> model <> "\"")
  assert string.contains(shown, "\"state\":\"ready\"")
  assert !string.contains(shown, "sk-good")
  let assert Ok(offered) =
    json.parse(
      get(world, "/api/v1/agents"),
      decode.at(["models"], decode.list(decode.string)),
    )
  assert list.contains(offered, model)

  // Without a restart a conversation runs with it, at its prices.
  let session = support.fresh("web")
  let path = "/api/v1/sessions/" <> session <> "/messages"
  let text = [#("text", json.string(session)), #("model", json.string(model))]
  let assert #(202, _) =
    support.post(path, "", "k", text)
    |> api_session_support.with_cookie(world.admin.cookie)
    |> api_session_support.with_key(world.admin.form_key)
    |> support.send(world.context, _)
  let #(key, body) = support.claim_until(world.context, session, 100)
  assert support.text_of(body, "model") == model
  let turn =
    support.Turn(
      support.text_of(body, "turn_id"),
      support.text_of(body, "token"),
      key,
    )
  let #(status, answer) =
    support.call(
      world.context,
      turn,
      turn.token,
      "model-calls",
      "one",
      support.model_body(model),
    )
  assert status == 200
  assert string.contains(answer, "From the web")
  let assert Ok(fixture.Asked(authorization:, body:)) =
    process.receive(asked, 1000)
  assert authorization == "Bearer sk-good"
  assert string.contains(body, "\"model\":\"m-web\"")
  assert usage.turn_costs(world.database, [turn.id])
    == Ok([#(turn.id, usage.TurnCost(340, 0))])

  // The provider goes, and with it the model.
  let gone =
    api_session_support.ask(world.admin, Delete, world.path)
    |> api_session_support.with_key(world.admin.form_key)
  let assert #(204, _) = support.send(world.context, gone)
  assert support.send(world.context, gone)
    == #(404, "{\"error\":\"unknown_provider\"}")
  assert !string.contains(get(world, "/api/v1/agents"), model)
  assert support.call(
      world.context,
      turn,
      turn.token,
      "model-calls",
      "two",
      support.model_body(model),
    ).0
    == 409

  let entries =
    log.after(world.database, before)
    |> log.targeting("model-provider/" <> world.name)
  let person = audit.Person(world.id)
  assert log.who(entries)
    == [
      #("model.provider.added", person, None, audit.Done),
      #("model.provider.removed", person, None, audit.Done),
    ]
  assert !string.contains(string.inspect(entries), "sk-good")
}

pub fn new_chats_use_the_stored_provider_and_model_order_test() -> Nil {
  use world <- world(None)
  let second = support.fresh("a")
  use <- fixture.cleaned(world.database, second)
  let address = "http://models.invalid/v1"
  let save = fn(names, previous) {
    let rows = json.array(names, fixture.model_json(_, fixture.model))
    let fields = [#("models", rows), #("revision", previous)]
    revision(put(world, fixture.openai(address, fields)))
  }
  fixture.first_chat(world.context, secret, [], None)
  let first = save(["z", "a"], json.null())
  let other = World(..world, path: "/api/v1/model-providers/" <> second)
  let _ = revision(put(other, fixture.openai(address, [])))

  let check = fn(extra, expected) {
    fixture.first_chat(world.context, secret, extra, Some(expected))
  }
  check([], world.name <> "/z")
  let _ = save(["y", "b"], json.int(first))
  check([], world.name <> "/y")
  let assert Some(stored) =
    named(model_providers.all(world.database), world.name)
  let assert Some(vault) = web_providers.vault(world.context)
  let assert Ok(rotated) = web_providers.seal(vault, stored, "sk-new")
  let assert Ok(True) =
    model_providers.replace_key(
      world.database,
      before: stored,
      sealed_key: rotated.sealed_key,
    )
  check([], world.name <> "/y")
  let routes =
    list.append(
      model_setting_test.settings("A", "alpha"),
      model_setting_test.settings("Z", "zulu"),
    )
  check([#("KUMONREN_ADDITIONAL_MODELS", "Z,A"), ..routes], "zulu")
  let assert Ok(True) = model_providers.remove(world.database, world.name)
  let _ = save(["z", "a"], json.null())
  check([], second <> "/m-web")
}

pub fn a_provider_is_tested_before_it_is_saved_test() -> Nil {
  use world <- world(None)
  let asked = process.new_subject()
  let address = fixture.serve(asked)
  let check = fn(body) {
    fixture.change(world.admin, Post, world.path <> "/check", body)
    |> support.send(world.context, _)
  }
  let before = log.mark(world.database)
  assert check(fixture.openai(address, [])) == #(200, "{\"ok\":true}")
  assert log.after(world.database, before)
    |> log.targeting("model-provider/" <> world.name)
    |> log.who
    == [
      #("model.provider.checked", audit.Person(world.id), None, audit.Done),
    ]
  assert check(fixture.openai(address, [#("key", json.string("bad"))]))
    == #(200, "{\"ok\":false,\"category\":\"unauthorized\"}")
  assert model_providers.all(world.database)
    |> named(world.name)
    == None

  // A stored key is tested too, and goes nowhere else.
  let stored = revision(put(world, fixture.openai(address, [])))
  let kept = [#("key", json.null()), #("revision", json.int(stored))]
  assert check(fixture.openai(address, kept)) == #(200, "{\"ok\":true}")
  let elsewhere = fixture.openai("http://other.invalid/v1", kept)
  assert check(elsewhere) == invalid("key")
  assert put(world, elsewhere) == invalid("key")
}

fn named(
  all: Result(List(model_providers.Stored), storage.Failure),
  name: String,
) -> Option(model_providers.Stored) {
  let assert Ok(all) = all
  list.find(all, fn(one) { one.name == name }) |> option.from_result
}

pub fn two_administrators_do_not_overwrite_each_other_test() -> Nil {
  use world <- world(None)
  let address = "http://models.invalid/v1"
  let first = revision(put(world, fixture.openai(address, [])))
  let changed = #(409, "{\"error\":\"provider_changed\"}")
  assert put(world, fixture.openai(address, [])) == changed
  let at = fn(revision) {
    fixture.openai(address, [
      #("key", json.string("sk-new")),
      #("revision", json.int(revision)),
    ])
  }
  let second = revision(put(world, at(first)))
  assert put(world, at(first)) == changed
  let assert Some(stored) =
    model_providers.all(world.database) |> named(world.name)
  assert web_providers.key(world.context, stored) == Ok("sk-new")

  // A form from before a removal does not overwrite who came after.
  let gone =
    api_session_support.ask(world.admin, Delete, world.path)
    |> api_session_support.with_key(world.admin.form_key)
  let assert #(204, _) = support.send(world.context, gone)
  let third = revision(put(world, fixture.openai(address, [])))
  assert third > second && second > first
  assert put(world, at(second)) == changed
}

pub fn only_an_administrator_sees_and_changes_providers_test() -> Nil {
  use world <- world(None)
  let #(context, other, _) = api_session_support.company(world.context, "Bo")
  let forbidden = #(403, "{\"error\":\"forbidden\"}")
  let body = fixture.openai("http://models.invalid/v1", [])
  let send = support.send(context, _)
  assert send(api_session_support.ask(other, Get, "/api/v1/model-providers"))
    == forbidden
  assert send(fixture.change(other, Put, world.path, body)) == forbidden
  assert send(fixture.change(other, Post, world.path <> "/check", body))
    == forbidden
  assert send(
      api_session_support.ask(other, Delete, world.path)
      |> api_session_support.with_key(other.form_key),
    )
    == forbidden
}

pub fn a_wrong_setting_is_named_test() -> Nil {
  use world <- world(None)
  let refused = fn(more, field) {
    assert put(world, fixture.openai("http://models.invalid/v1", more))
      == invalid(field)
  }
  let models = fn(models) { [#("models", json.preprocessed_array(models))] }
  let with = fn(number: #(String, Int)) {
    models([
      fixture.model_json("m", list.key_set(fixture.model, number.0, number.1)),
    ])
  }
  refused([#("address", json.string(""))], "address")
  refused([#("role", json.string(""))], "sign_in")
  refused(models([]), "models")
  refused(models([fixture.model_json("", fixture.model)]), "models")
  refused(with(#("input_price", 0)), "input_price")
  refused(with(#("context_tokens", 1000)), "context_tokens")
  refused(with(#("turn_limit_micro", 1)), "turn_limit_micro")
  refused(models([fixture.model_json("a b", fixture.model)]), "model")
  refused(models([fixture.model_json("m", [])]), "input_price")
}

/// Its key is enough: the hub speaks the format of Anthropic itself.
pub fn anthropic_needs_no_model_gateway_test() -> Nil {
  use world <- world(None)
  let anthropic = fixture.openai("", [#("kind", json.string("anthropic"))])
  let _ = revision(put(world, anthropic))
  let kept = get(world, "/api/v1/model-providers")
  assert !string.contains(kept, "no_gateway")
  let assert Ok(context) = web_providers.added(world.context)
  assert model_setting.names(context.model, context.additional_models)
    |> list.contains(world.name <> "/m-web")
}

pub fn a_cloud_role_signs_in_through_the_model_gateway_test() -> Nil {
  let asked = process.new_subject()
  let gateway = fixture.serve(asked)
  use world <- world(Some(gateway))
  let bedrock =
    fixture.openai("", [
      #("kind", json.string("bedrock")),
      #("region", json.string("eu-west-1")),
      #("role", json.string("arn:aws:iam::123456789012:role/models")),
      #("key", json.null()),
    ])
  let assert #(200, "{\"ok\":true}") =
    fixture.change(world.admin, Post, world.path <> "/check", bedrock)
    |> support.send(world.context, _)
  let assert Ok(fixture.Asked(authorization:, body:)) =
    process.receive(asked, 1000)
  // The key of the hub for the gateway, which has the role of the cloud.
  assert authorization == "Bearer provider-key"
  assert string.contains(body, "\"model\":\"kumonren/bedrock/m-web\"")
  assert string.contains(
    body,
    "\"aws_role_name\":\"arn:aws:iam::123456789012:role/models\"",
  )
  let _ = revision(put(world, bedrock))

  // Without the gateway the list says why the models are missing.
  let world = World(..world, context: fixture.hub(world.context, secret, None))
  assert string.contains(
    get(world, "/api/v1/model-providers"),
    "\"state\":\"no_gateway\"",
  )
  assert !string.contains(get(world, "/api/v1/agents"), world.name)
  assert put(world, bedrock) == #(409, "{\"error\":\"no_model_gateway\"}")
}

pub fn a_key_is_sealed_again_with_a_new_secret_test() -> Nil {
  use world <- world(None)
  let assert #(200, _) = put(world, fixture.openai("http://m.invalid/v1", []))
  let stored = fn() {
    let assert Some(one) =
      model_providers.all(world.database) |> named(world.name)
    one
  }
  let new = string.repeat("n", 32)
  let after = fixture.hub(world.context, new, None)
  // Another secret does not open it: its models are away, and the list says so.
  assert web_providers.key(after, stored()) == Error(web_providers.KeyClosed)
  assert string.contains(
    get(World(..world, context: after), "/api/v1/model-providers"),
    "\"state\":\"key_closed\"",
  )
  let assert Ok(renewed) = mcp_hub.vault(new)
  let assert Ok(both) = mcp_vault.accept_previous_secret(renewed, secret)
  let assert Ok(report) = reseal.run(world.database, both)
  assert string.contains(report, "Keys of model providers sealed again: 1.")
  assert web_providers.key(after, stored()) == Ok("sk-good")
  let assert Ok(report) = reseal.run(world.database, both)
  assert string.contains(report, "sealed again: 0.")
}

/// A turn with one of these models would fail for good if it were judged
/// without their list.
pub fn a_list_that_is_not_read_only_delays_the_work_test() -> Nil {
  use world <- world(None)
  let away =
    Context(..world.context, kept_providers: fn() { Error(storage.Unavailable) })
  assert support.claim(away, "k") == #(503, "{\"error\":\"try_again\"}")
  let passed = process.new_subject()
  web_providers.pass(away, "test", fn(_) { process.send(passed, Nil) })
  assert process.receive(passed, 0) == Error(Nil)
  web_providers.pass(world.context, "test", fn(_) { process.send(passed, Nil) })
  assert process.receive(passed, 1000) == Ok(Nil)
}

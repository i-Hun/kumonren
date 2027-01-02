//// The browser tools through the engine route, with a launcher that answers
//// as the browser sandbox would.

import approval_rules
import audit
import autonomy_store
import browser
import exception
import gleam/bit_array
import gleam/bytes_tree
import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/http
import gleam/http/request
import gleam/http/response
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import hub/autonomy
import hub/browser_setup.{Browser}
import hub/browser_tool
import hub/company_people
import hub/context.{type Context, Context}
import hub/delegation_support as turns
import hub/policy_decision
import hub/policy_examples
import hub/policy_preview
import hub/reseal
import hub/send_support
import hub/shut_out
import hub/support.{type Turn}
import mcp_hub
import mcp_vault
import mist
import models
import person_autonomy
import storage

const password = "s3cret-of-ann"

const denied = #(403, "{\"error\":\"tool_denied\"}")

type World {
  World(
    context: Context,
    asked: Subject(String),
    recorded: Subject(audit.Action),
  )
}

fn printed(script: String, origin: String) -> String {
  let has = string.contains(script, _)
  let there = [
    #("url", json.string(origin <> "/login")),
    #("origin", json.string(origin)),
  ]
  case has("# screenshot"), has("# sign_in"), has("# describe") {
    True, _, _ -> bit_array.base64_encode(<<255, 216, 255, 224, 0, 16>>, True)
    _, True, _ ->
      json.to_string(
        json.object([
          #("url", json.string("https://site.test/?p=" <> password)),
          #("title", json.string("Hello " <> password)),
          #("filled", json.array(["password"], json.string)),
        ]),
      )
    _, _, True ->
      json.to_string(json.object([#("label", json.string("Buy now")), ..there]))
    _, _, _ ->
      json.to_string(json.object([#("title", json.string("Sign in")), ..there]))
  }
}

fn launcher(
  received: request.Request(mist.Connection),
  asked: Subject(String),
) -> response.Response(mist.ResponseData) {
  let assert Ok(read) = mist.read_body(received, 200_000)
  let assert Ok(body) = bit_array.to_string(read.body)
  let #(status, reply) = case received.method {
    http.Put -> {
      process.send(asked, "start " <> received.path)
      #(204, "")
    }
    _ -> {
      let command = support.text_of(body, "command")
      // The first line of a script names it.
      let name = case string.split_once(command, "\n") {
        Ok(#(line, _)) -> line
        Error(Nil) -> command
      }
      process.send(asked, "look " <> received.path <> " " <> name)
      // A browser of this token has gone on to another site.
      let origin = case request.get_header(received, "authorization") {
        Ok("Bearer moved") -> "https://other.test"
        _ -> "https://site.test"
      }
      #(
        200,
        json.to_string(
          json.object([
            #("exit_code", json.int(0)),
            #("timed_out", json.bool(False)),
            #("cut", json.bool(False)),
            #("output", json.string(printed(command, origin))),
          ]),
        ),
      )
    }
  }
  response.new(status)
  |> response.set_body(mist.Bytes(bytes_tree.from_string(reply)))
}

fn with_browser(run: fn(World) -> Nil) -> Nil {
  use database <- support.with_database
  let asked = process.new_subject()
  let recorded = process.new_subject()
  let ports = process.new_subject()
  let assert Ok(server) =
    mist.new(launcher(_, asked))
    |> mist.bind("127.0.0.1")
    |> mist.port(0)
    |> mist.after_start(fn(port, _, _) { process.send(ports, port) })
    |> mist.start
  let assert Ok(port) = process.receive(ports, 2000)
  let assert Ok(vault) = mcp_hub.vault(string.repeat("v", 32))
  let context = support.hub(database, None)
  let assert Ok(route) = models.seeing(context.route, 1000)
  let url = "http://127.0.0.1:" <> int.to_string(port)
  let context =
    Context(
      ..context,
      route:,
      // The installation's default: what a person's own mode says shows.
      autonomy: autonomy.Full,
      browser: Some(Browser(url, "secret", vault)),
      record: fn(action) {
        process.send(recorded, action)
        Ok(Nil)
      },
    )
  support.drain(context)
  run(World(context, asked, recorded))
  process.unlink(server.pid)
  process.send_exit(server.pid)
}

fn call(context: Context, turn: Turn, tool: String) -> #(Int, String) {
  call_as(context, turn, support.fresh("call"), tool, "{}")
}

fn call_as(
  context: Context,
  turn: Turn,
  id: String,
  tool: String,
  arguments: String,
) -> #(Int, String) {
  support.call(context, turn, turn.token, "send", "send", [
    #("call_id", json.string(id)),
    #("tool", json.string(tool)),
    #("arguments", json.string(arguments)),
  ])
}

/// A conversation with a turn that an engine holds, in this mode if any.
fn chat(
  context: Context,
  mode: Option(person_autonomy.ConversationMode),
) -> #(String, Turn) {
  let session = support.fresh("chat")
  let assert #(202, _) =
    support.message(context, session, "Compare " <> session)
  case mode {
    None -> Nil
    Some(mode) -> {
      let assert Ok(Nil) = {
        use tx <- storage.transaction(
          context.database,
          autonomy_store.NotStored,
        )
        autonomy_store.set_conversation(
          tx,
          person: "local",
          session_id: session,
          value: Some(person_autonomy.Conversation(mode:, quote: None)),
        )
      }
      Nil
    }
  }
  #(session, turns.take(context, session).0)
}

/// Ends the claim of a waiting turn, answers its one card and claims it again.
fn answered(
  context: Context,
  session: String,
  turn: Turn,
  decision: String,
) -> #(Turn, String) {
  let assert #(200, _) = send_support.wait(context, turn)
  let assert [card] = send_support.cards(context, session)
  let assert #(200, _) =
    send_support.answer(context, session, turn.id, card, decision)
  #(send_support.resume(context, session), card.arguments)
}

/// The scripts of this name that ran, of all that were asked for until now.
fn ran(asked: Subject(String), name: String) -> Int {
  case process.receive(asked, 0) {
    Ok(line) ->
      case string.ends_with(line, "# " <> name) {
        True -> 1 + ran(asked, name)
        False -> ran(asked, name)
      }
    Error(Nil) -> 0
  }
}

const element = "{\"ref\":1}"

fn store(context: Context, address: String) -> #(Int, String) {
  support.send(
    context,
    support.post("/api/v1/sign-ins", support.access_token, "sign-in", [
      #("address", json.string(address)),
      #("username", json.string("ann")),
      #("password", json.string(password)),
    ]),
  )
}

pub fn a_stored_sign_in_is_filled_and_never_told_test() -> Nil {
  use World(context:, asked:, recorded:) <- with_browser
  let assert #(201, stored) = store(context, "https://Site.test/login")
  assert !string.contains(stored, password)
  let session = support.fresh("chat")
  let assert #(202, _) =
    support.message(context, session, "Compare " <> session)
  let #(turn, claim) = turns.take(context, session)
  list.each(
    [
      "browser_open", "browser_read", "browser_click", "browser_type",
      "browser_screenshot", "browser_sign_in",
    ],
    fn(tool) {
      assert list.contains(turns.tools(claim), tool)
    },
  )
  // A sign-in cannot be taken back, so the person is asked without a choice too.
  let id = support.fresh("call")
  assert call_as(context, turn, id, "browser_sign_in", "{}")
    == send_support.waiting
  let assert Ok("start /v1/sandboxes/w-" <> _) = process.receive(asked, 1000)
  assert ran(asked, "sign_in") == 0
  let #(turn, card) = answered(context, session, turn, "approve")
  assert string.contains(card, "Sign in to https://site.test as ann")
  assert !string.contains(card, password)
  let #(status, reply) = call_as(context, turn, id, "browser_sign_in", "{}")
  assert status == 200
  assert string.contains(reply, "[hidden]")
  assert !string.contains(reply, password)
  assert call_as(context, turn, id, "browser_sign_in", "{}") == #(status, reply)
  assert ran(asked, "sign_in") == 1
  let action = entry(recorded, "browser.sign_in")
  assert #(action.name, action.target, action.outcome)
    == #("browser.sign_in", "turn/" <> turn.id, audit.Allowed)

  let assert #(200, shot) = call(context, turn, "browser_screenshot")
  assert string.contains(shot, "\"image\":\"")
  turns.finish(context, turn, "done")
}

/// The first entry of this name; others come before it.
fn entry(recorded: Subject(audit.Action), name: String) -> audit.Action {
  let assert Ok(action) = process.receive(recorded, 1000)
  case action.name == name {
    True -> action
    False -> entry(recorded, name)
  }
}

pub fn a_click_goes_without_a_question_in_normal_mode_test() -> Nil {
  use World(context:, asked:, recorded:) <- with_browser
  let #(_, turn) = chat(context, None)
  let id = support.fresh("call")
  let assert #(200, reply) =
    call_as(context, turn, id, "browser_click", element)
  assert string.contains(reply, "done")
  assert ran(asked, "click") == 1
  // Nobody was asked, so the action log says where it was done.
  let action = entry(recorded, "browser.click")
  assert #(action.target, action.outcome, dict.get(action.facts, "host"))
    == #("turn/" <> turn.id, audit.Allowed, Ok(audit.Code("site.test")))
  turns.finish(context, turn, "done")
}

pub fn a_click_waits_when_the_person_asks_about_everything_test() -> Nil {
  use World(context:, asked:, ..) <- with_browser
  let #(session, turn) = chat(context, Some(person_autonomy.AskAboutAll))
  let id = support.fresh("call")
  assert call_as(context, turn, id, "browser_click", element)
    == send_support.waiting
  assert ran(asked, "click") == 0
  let #(turn, card) = answered(context, session, turn, "deny")
  assert string.contains(card, "Buy now")
  assert string.contains(card, "https://site.test/login")
  let denied = call_as(context, turn, id, "browser_click", element)
  assert string.contains(send_support.content(denied), "denied")
  assert ran(asked, "click") == 0
  turns.finish(context, turn, "done")
}

pub fn a_click_waits_on_an_installation_that_asks_about_all_test() -> Nil {
  use World(context:, asked:, ..) <- with_browser
  let context = Context(..context, autonomy: autonomy.Read)
  let #(_, turn) = chat(context, None)
  let id = support.fresh("call")
  assert call_as(context, turn, id, "browser_click", element)
    == send_support.waiting
  assert ran(asked, "click") == 0
  let assert #(200, _) = send_support.wait(context, turn)
  Nil
}

/// A draft rule for a tool of the browser is applied, and says what the call
/// then meets.
pub fn a_preview_says_what_a_call_of_the_browser_meets_test() -> Nil {
  use World(context:, ..) <- with_browser
  let preview = fn(rules) {
    let named =
      list.map(browser.tools, policy_decision.Example("local", None, _))
    let draft = policy_preview.Draft(None, rules, [], named)
    let assert Ok(found) = policy_preview.run(context, draft, "local")
    list.zip(browser.tools, found.rows)
  }
  let verdicts = fn() {
    let #(_, turn) = chat(context, None)
    list.map(browser.tools, fn(tool) {
      let reply = call_as(context, turn, support.fresh("call"), tool, element)
      case reply == send_support.waiting {
        True -> policy_decision.Ask
        False -> policy_decision.Allow
      }
    })
  }
  let ann = company_people.someone(context.database, "Ann").id
  let rule = approval_rules.Rule("browser_read", [ann])
  let rows = preview([rule])
  assert list.map(rows, fn(row) { { row.1 }.before.verdict }) == verdicts()
  let assert Ok(read) = list.key_find(rows, "browser_read")
  assert read.changed
  assert read.after
    == policy_decision.Decision(
      policy_decision.Ask,
      policy_decision.ByRule,
      [ann],
      [],
    )
  // Without examples the rule brings its own, and it is not reported as unknown.
  let draft = policy_preview.Draft(None, [rule], [], [])
  let assert Ok(found) = policy_preview.run(context, draft, "local")
  let example = Some(policy_decision.Example("local", None, "browser_read"))
  assert list.any(found.rows, fn(row) { row.example == example && row.changed })
  assert !list.contains(found.gaps, policy_examples.UnknownTool("browser_read"))

  let assert Ok(Nil) =
    approval_rules.put(
      context.database,
      tool: "browser_read",
      approvers: [ann],
      person: "local",
    )
  use <- exception.defer(fn() {
    let assert Ok(_) = approval_rules.remove(context.database, "browser_read")
  })
  assert list.map(rows, fn(row) { { row.1 }.after.verdict }) == verdicts()
  // An installation without a browser has none of its tools.
  let without = Context(..context, browser: None)
  let named =
    policy_preview.Draft(..draft, examples: [
      policy_decision.Example("local", None, "browser_read"),
    ])
  let assert Ok(found) = policy_preview.run(without, named, "local")
  assert list.map(found.rows, fn(row) { row.after.reason })
    == [policy_decision.NoTool]
}

pub fn a_yes_does_not_follow_the_browser_to_another_site_test() -> Nil {
  use World(context:, asked:, ..) <- with_browser
  let #(session, turn) = chat(context, Some(person_autonomy.AskAboutAll))
  let id = support.fresh("call")
  let typing = "{\"ref\":1,\"text\":\"hi\",\"submit\":true}"
  assert call_as(context, turn, id, "browser_type", typing)
    == send_support.waiting
  let #(turn, _) = answered(context, session, turn, "approve")
  let assert Some(setup) = context.browser
  let moved =
    Context(..context, browser: Some(Browser(..setup, token: "moved")))
  let reply = call_as(moved, turn, id, "browser_type", typing)
  assert string.contains(send_support.content(reply), "browser_read")
  assert ran(asked, "type") == 0
  turns.finish(context, turn, "done")
}

pub fn only_an_interactive_turn_signs_in_test() -> Nil {
  use World(context:, asked:, ..) <- with_browser
  let turn = support.claimed(context, support.fresh("chat"))
  // Asked again on every call: this turn has become a run of reports.
  let automated = Context(..context, reports: ["daily"])
  assert call(automated, turn, "browser_sign_in") == denied
  assert process.receive(asked, 100) == Error(Nil)
  turns.finish(context, turn, "done")
}

pub fn the_sandbox_of_the_browser_is_the_persons_own_test() -> Nil {
  let name = browser_tool.box_name("local")
  assert string.length(name) == 34
  assert name != browser_tool.box_name("another")
}

pub fn shutting_a_person_out_forgets_their_sign_ins_test() -> Nil {
  use database <- support.with_database
  let person = company_people.someone(database, "Ann").id
  let assert Ok(Nil) =
    browser.save(
      database,
      person:,
      origin: "https://site.test",
      username: "ann",
      sealed: <<1>>,
    )
  let assert Ok(_) = shut_out.disable(database, person)
  assert browser.list(database, person) == Ok([])
}

pub fn a_changed_secret_seals_the_site_passwords_again_test() -> Nil {
  use database <- support.with_database
  let old = string.repeat("o", 32)
  let new = support.fresh(string.repeat("n", 32))
  let assert Ok(before) = mcp_hub.vault(old)
  let assert Ok(after) = mcp_hub.vault(new)
  let assert Ok(both) = mcp_vault.accept_previous_secret(after, old)
  let person = support.fresh("person")
  let origin = "https://site.test"
  let assert Ok(sealed) =
    mcp_vault.seal_site_password(before, person, origin, password)
  let assert Ok(Nil) =
    browser.save(database, person:, origin:, username: "ann", sealed:)
  let assert Ok(report) = reseal.run(database, both)
  assert string.starts_with(report, "Site passwords sealed again: ")
  let assert Ok(Some(stored)) = browser.find(database, person:, origin:)
  assert mcp_vault.open_site_password(after, person, origin, stored.sealed)
    == Ok(password)
  let assert Ok(Nil) = browser.forget(database, person)
  Nil
}

//// The browser tools through the engine route, with a launcher that answers
//// as the browser sandbox would.

import approval_rules
import audit
import autonomy_store
import browser
import exception
import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/autonomy
import hub/browser_setup.{Browser}
import hub/browser_tool
import hub/browser_tool_support.{type World, World} as fixture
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
import person_autonomy

const password = "s3cret-of-ann"

const denied = #(403, "{\"error\":\"tool_denied\"}")

fn with_browser(run: fn(World) -> Nil) -> Nil {
  fixture.with_browser(password, run)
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
  let #(turn, card) = fixture.answered(context, session, turn, "approve")
  assert string.contains(card, "Sign in to https://site.test as ann")
  assert !string.contains(card, password)
  let #(status, reply) = call_as(context, turn, id, "browser_sign_in", "{}")
  assert status == 200
  assert string.contains(reply, "[hidden]")
  assert !string.contains(reply, password)
  assert call_as(context, turn, id, "browser_sign_in", "{}") == #(status, reply)
  assert ran(asked, "sign_in") == 1
  let action = fixture.entry(recorded, "browser.sign_in")
  assert #(action.name, action.target, action.outcome)
    == #("browser.sign_in", "turn/" <> turn.id, audit.Allowed)

  let assert #(200, shot) = call(context, turn, "browser_screenshot")
  assert string.contains(shot, "\"image\":\"")
  turns.finish(context, turn, "done")
}

pub fn critical_sign_in_requires_a_human_despite_standing_permission_test() -> Nil {
  use World(context:, asked:, ..) <- with_browser
  let tool = "browser_sign_in"
  let assert #(201, _) = store(context, "https://site.test/login")
  let assert Ok(Nil) =
    autonomy_store.set_tool(
      context.database,
      person: "local",
      tool:,
      value: Some(person_autonomy.AgentDecides),
    )
  use <- exception.defer(fn() {
    let assert Ok(Nil) =
      autonomy_store.set_tool(
        context.database,
        person: "local",
        tool:,
        value: None,
      )
  })

  let draft =
    policy_preview.Draft(Some(autonomy.Critical), [], [], [
      policy_decision.Example("local", None, tool),
    ])
  let assert Ok(preview) = policy_preview.run(context, draft, "local")
  let assert [row] = preview.rows
  assert row.before.verdict == policy_decision.Allow
  assert row.after.verdict == policy_decision.Ask
  assert row.after.approvers == ["local"]

  // The saved permission really does allow the sign-in at Full.
  let #(_, turn) = fixture.chat(context, None)
  let assert #(200, _) = call(context, turn, tool)
  assert ran(asked, "sign_in") == 1
  turns.finish(context, turn, "done")

  let critical = Context(..context, autonomy: autonomy.Critical)
  let #(session, turn) =
    fixture.chat(critical, Some(person_autonomy.Chosen(person_autonomy.Yolo)))
  let id = support.fresh("call")
  assert call_as(critical, turn, id, tool, "{}") == send_support.waiting
  assert ran(asked, "sign_in") == 0
  let #(turn, card) = fixture.answered(critical, session, turn, "deny")
  assert string.contains(card, "Sign in to https://site.test as ann")
  let reply = call_as(critical, turn, id, tool, "{}")
  assert string.contains(send_support.content(reply), "denied")
  assert ran(asked, "sign_in") == 0
  turns.finish(critical, turn, "done")
}

pub fn a_click_goes_without_a_question_in_normal_mode_test() -> Nil {
  use World(context:, asked:, recorded:) <- with_browser
  let #(_, turn) = fixture.chat(context, None)
  let id = support.fresh("call")
  let assert #(200, reply) =
    call_as(context, turn, id, "browser_click", element)
  assert string.contains(reply, "done")
  assert ran(asked, "click") == 1
  let action = fixture.entry(recorded, "browser.click")
  assert #(action.target, action.outcome)
    == #("turn/" <> turn.id, audit.Allowed)
  assert dict.to_list(action.facts)
    == [#("host", audit.Code("checkout.test:8443"))]
  turns.finish(context, turn, "done")
}

const typing = "{\"ref\":1,\"text\":\"private typed text\",\"submit\":true}"

pub fn approved_steps_log_only_the_resulting_host_not_the_preview_test() -> Nil {
  use #(step, arguments, host) <- list.each([
    #("click", element, "checkout.test:8443"),
    #("type", typing, "results.test:9443"),
  ])
  use World(context:, asked:, recorded:) <- with_browser
  let #(session, turn) =
    fixture.chat(context, Some(person_autonomy.AskAboutAll))
  let id = support.fresh("call")
  let act = fn(turn) {
    call_as(context, turn, id, "browser_" <> step, arguments)
  }
  assert act(turn) == send_support.waiting
  let #(turn, card) = fixture.answered(context, session, turn, "approve")
  assert string.contains(card, "https://site.test/login")
  let reply = send_support.content(act(turn))
  assert string.contains(reply, "https://" <> host <> "/private-")
  assert ran(asked, step) == 1
  let action = fixture.entry(recorded, "browser." <> step)
  assert #(action.target, action.outcome)
    == #("turn/" <> turn.id, audit.Allowed)
  assert dict.to_list(action.facts) == [#("host", audit.Code(host))]
  turns.finish(context, turn, "done")
}

pub fn a_page_without_a_host_leaves_no_host_fact_test() -> Nil {
  let pages = [#("blank", "about:blank"), #("ftp", "ftp://files.test")]
  use #(token, url) <- list.each(pages)
  use World(context:, recorded:, ..) <- with_browser
  let assert Some(setup) = context.browser
  let hub = Context(..context, browser: Some(Browser(..setup, token:)))
  let #(_, turn) = fixture.chat(hub, None)
  let reply =
    call_as(hub, turn, support.fresh("call"), "browser_click", element)
  assert string.contains(send_support.content(reply), url)
  let action = fixture.entry(recorded, "browser.click")
  assert action.outcome == audit.Allowed
  assert action.facts == dict.new()
  turns.finish(hub, turn, "done")
}

pub fn a_click_waits_when_the_person_asks_about_everything_test() -> Nil {
  use World(context:, asked:, ..) <- with_browser
  let #(session, turn) =
    fixture.chat(context, Some(person_autonomy.AskAboutAll))
  let id = support.fresh("call")
  assert call_as(context, turn, id, "browser_click", element)
    == send_support.waiting
  assert ran(asked, "click") == 0
  let #(turn, card) = fixture.answered(context, session, turn, "deny")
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
  let #(_, turn) = fixture.chat(context, None)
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
    let #(_, turn) = fixture.chat(context, None)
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
  use World(context:, asked:, recorded:) <- with_browser
  let #(session, turn) =
    fixture.chat(context, Some(person_autonomy.AskAboutAll))
  let id = support.fresh("call")
  assert call_as(context, turn, id, "browser_type", typing)
    == send_support.waiting
  let #(turn, _) = fixture.answered(context, session, turn, "approve")
  let assert Some(setup) = context.browser
  let moved =
    Context(..context, browser: Some(Browser(..setup, token: "moved")))
  let reply = call_as(moved, turn, id, "browser_type", typing)
  assert string.contains(send_support.content(reply), "browser_read")
  assert ran(asked, "type") == 0
  let action = fixture.entry(recorded, "browser.type")
  assert action.outcome == audit.Denied
  assert action.facts == dict.new()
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

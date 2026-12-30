//// Automatic reviews of nested work spend the original turn's allowance.

import approval_rules
import audit
import delegation
import exception
import gleam/dict
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import hub/action_log_support as log
import hub/api_session_support as browser
import hub/autonomy
import hub/config.{Config}
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/mcp/tools_support
import hub/model_choice_test
import hub/model_setting
import hub/send_record
import hub/send_support
import hub/steering_postgres_test as inbox
import hub/support.{type Turn}
import hub/team_board_support.{type World, World} as board
import models
import task_models
import usage
import wisp/simulate

const studio = "studio"

const automatic_yes = "{\"content\":\"{\\\"allow\\\":true}\",\"tool_calls\":[]}"

fn depth(context: Context, limit: Int) -> Nil {
  let user = browser.sign_in(context)
  let request =
    browser.ask(user, http.Put, "/api/v1/autonomy/delegation")
    |> browser.with_key(user.form_key)
    |> simulate.json_body(json.object([#("max_depth", json.int(limit))]))
  assert support.send(context, request) == #(204, "")
}

fn spawn(context: Context, lead: Turn, call: String) -> Turn {
  let part = split.part(support.fresh(call), "")
  let args =
    split.arguments([part], 60)
    |> string.replace("\"parts\":", "\"background\":true,\"parts\":")
  let receipt = split.named(context, lead, call, args) |> send_support.content
  assert string.contains(receipt, delegation.task_id(lead.id, call, 0))
    as receipt
  let #(turn, claim) = split.take(context, part.title)
  assert support.text_of(claim, "model") == support.model
  turn
}

fn provider(sent: process.Subject(String)) -> models.Provider {
  models.provider(fn(request) {
    process.send(sent, request.request_id)
    let output = case string.starts_with(request.request_id, "approval/") {
      True -> automatic_yes
      False -> "{\"content\":\"The root can answer\",\"tool_calls\":[]}"
    }
    Ok(models.Answer(request.route, output, 100, 10, 0, 0))
  })
}

fn root(world: World) -> Turn {
  let title = support.fresh("Lead")
  let path =
    "/api/v1/teams/" <> world.team <> "/sessions/" <> title <> "/messages"
  let assert #(202, _) =
    board.post(world, path, title, [
      #("text", json.string(title)),
      #("model", json.string(studio)),
    ])
  let #(turn, claim) = split.take(world.context, title)
  assert support.text_of(claim, "model") == studio
  turn
}

fn ask(context: Context, turn: Turn, key: String, input: String) -> String {
  let assert #(200, body) =
    support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      key,
      support.model_body_with(studio, input),
    )
  support.text_of(body, "output")
}

fn finish_lead(context: Context, turn: Turn, answer: String) -> Nil {
  let updates = inbox.pending(context, turn)
  let events =
    list.map(updates, fn(update) { inbox.correction(update.0, update.1) })
  let assert #(200, _) = inbox.record(context, turn, "part-results", events)
  split.finish(context, turn, answer)
}

fn check_review(limit: Int, requests: Int, extra: Bool, reason: String) -> Nil {
  use hub <- tools_support.hub_at(autonomy.Full, tools_support.Works, fn(_) {
    Nil
  })
  use world <- split.with_board
  let db = world.database
  let sent = process.new_subject()
  let provider = provider(sent)
  let config = model_choice_test.settings()
  let assert [route] = config.additional_models
  let route =
    model_setting.Model(
      ..route,
      provider:,
      input_tokens: 50_000,
      turn_limit_micro: limit,
      turn_request_limit: requests,
    )
  let settings =
    Config(..config, autonomy: autonomy.Full, additional_models: [route])
  let context =
    context.build(db, settings, Some(provider)) |> support.with_sandboxes
  let context = Context(..context, mcp: hub.context.mcp)
  let hub = tools_support.Hub(..hub, context:)
  let #(company, ann, person) = browser.company(context, "Ann")
  let tool = hub.server <> "/find"
  let assert Ok(Nil) =
    approval_rules.put(
      db,
      tool:,
      approvers: [person, approval_rules.automatic],
      person: "local",
    )
  use <- exception.defer(fn() {
    let assert Ok(_) = approval_rules.remove(db, tool)
  })
  depth(context, 2)
  use <- exception.defer(fn() { depth(context, 1) })
  let root = root(World(..world, context:))
  let assert Ok(_) =
    task_models.configure_purpose(
      db,
      "team/" <> world.team,
      "subagent",
      Some(support.model),
      support.fresh("subagent"),
    )
  let _ = ask(context, root, "opening", "{\"messages\":[]}")
  let parent = spawn(context, root, "parent")
  let worker = spawn(context, parent, "worker")
  let ask_review = fn(id, arguments) {
    tools_support.call(hub, worker, id, "find", arguments)
  }
  let first = ask_review("first", "{\"id\":7}")
  let assert #(200, _) = first
  assert first != send_support.waiting
  assert tools_support.sends(hub) == 1
  let approval = "approval/" <> send_record.request_id(worker.id, "first")
  assert send_support.received(sent) == [root.id <> "/opening", approval]

  // Another open part increases what the root needs for its next answer.
  let extra = case extra {
    True -> Some(spawn(context, parent, "extra"))
    False -> option.None
  }
  let before = log.mark(db)
  let argument = "{\"id\":\"" <> string.repeat("x", 2500) <> "\"}"
  assert ask_review("second", argument) == send_support.waiting
  assert ask_review("first", "{\"id\":7}") == first
  assert send_support.received(sent) == []
  assert tools_support.sends(hub) == 0
  let assert [refusal] =
    log.after(db, before)
    |> log.named("model.request")
    |> log.targeting("turn/" <> worker.id)
  assert refusal.action.outcome == audit.Denied
  assert dict.get(refusal.action.facts, "reason") == Ok(audit.Code(reason))
  assert usage.turn_used(db, root.id, "") == Ok(#(460, 2))

  let id = send_record.request_id(worker.id, "second")
  let assert #(200, listed) =
    support.send(company, browser.ask(ann, http.Get, "/api/v1/approvals"))
  assert string.contains(listed, id)

  let input =
    "{\"messages\":[{\"role\":\"user\",\"content\":\""
    <> string.repeat("x", 30_000)
    <> "\"}]}"
  let answer = ask(context, root, "answer", input)
  assert string.contains(answer, "The root can answer")
  assert send_support.received(sent) == [root.id <> "/answer"]
  assert usage.turn_used(db, root.id, "") == Ok(#(800, 3))
  option.map(extra, fn(turn) { split.finish(context, turn, "Extra") })
  split.finish(context, worker, "Worker")
  finish_lead(context, parent, "Parent")
  finish_lead(context, root, "The root can answer")
}

pub fn nested_automatic_review_leaves_room_for_the_roots_answer_test() -> Nil {
  check_review(102_000, 10, True, "turn_limit_reached")
}

pub fn nested_automatic_review_leaves_the_roots_last_request_test() -> Nil {
  check_review(1_000_000, 3, False, "turn_request_limit_reached")
}

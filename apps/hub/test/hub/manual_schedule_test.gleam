import exception
import gleam/erlang/process
import gleam/http.{Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/time/timestamp
import hub/api_session_support as browser
import hub/company_people
import hub/context.{type Context}
import hub/delegation_support
import hub/openapi
import hub/support
import hub/trigger_loop
import people
import rights
import sessions
import trigger_loops
import triggers
import usage
import wisp.{type Request}
import wisp/simulate

const root = "/api/v1/triggers"

fn now() -> Int {
  timestamp.to_unix_seconds_and_nanoseconds(timestamp.system_time()).0
}

fn with_hub(run: fn(Context) -> Nil) -> Nil {
  use database <- support.with_database
  let provider =
    support.provider(process.new_subject(), support.model, fn() { Nil })
  run(support.with_sandboxes(support.hub(database, Some(provider))))
}

fn make(
  context: Context,
  person: String,
  team: Option(String),
  conversation: Option(String),
  plan: triggers.Plan,
  run: fn(String) -> Nil,
) -> Nil {
  let assert Ok(id) =
    triggers.create(
      context.database,
      person_id: person,
      draft: triggers.draft(
        team,
        support.fresh("Manual report"),
        "Check the orders.",
        conversation,
        plan,
        None,
        triggers.kept,
      ),
      now: now(),
    )
  use <- remove_after(context, person, id)
  run(id)
}

fn remove_after(
  context: Context,
  person: String,
  id: String,
  run: fn() -> Nil,
) -> Nil {
  use <- exception.defer(fn() {
    let assert Ok(True) =
      triggers.remove(context.database, person_id: person, id:)
    Nil
  })
  run()
}

fn start(id: String, key: String) -> Request {
  support.post(root <> "/" <> id <> "/runs", support.access_token, key, [])
}

fn stop(id: String, run_id: String) -> Request {
  support.post(
    root <> "/" <> id <> "/runs/" <> run_id <> "/stop",
    support.access_token,
    "unused",
    [],
  )
}

fn ask_as(
  context: Context,
  who: browser.Browser,
  request: Request,
) -> #(Int, String) {
  request
  |> browser.with_cookie(who.cookie)
  |> browser.with_key(who.form_key)
  |> support.send(context, _)
}

fn history(context: Context, id: String) -> List(openapi.Value) {
  let assert #(200, body) =
    simulate.request(Get, root <> "/" <> id <> "/runs")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> support.send(context, _)
  let assert Some(runs) =
    openapi.items(openapi.at(openapi.parse(body), ["runs"]))
  runs
}

fn state(run: openapi.Value, name: String) -> Nil {
  assert openapi.at(run, ["state"]) == openapi.Text(name)
}

fn saved(context: Context, id: String) -> triggers.Trigger {
  let assert Ok(all) = triggers.of_person(context.database, "local")
  let assert Ok(found) = list.find(all, fn(trigger) { trigger.id == id })
  found
}

pub fn manual_start_replays_concurrently_and_keeps_the_next_cron_test() -> Nil {
  use context <- with_hub
  use second_database <- support.with_database
  use id <- make(context, "local", None, None, triggers.cron("@daily", "UTC"))
  let schedule = saved(context, id)
  let replies = process.new_subject()
  let request = start(id, support.fresh("double-click"))
  let second = context.Context(..context, database: second_database)
  list.each([context, second], fn(context) {
    let _ =
      process.spawn_unlinked(fn() {
        process.send(replies, support.send(context, request))
      })
    Nil
  })
  let assert Ok(#(202, body)) = process.receive(replies, within: 3000)
  let run_id = support.text_of(body, "id")
  let assert Ok(#(202, other)) = process.receive(replies, within: 3000)
  assert support.text_of(other, "id") == run_id
  let assert [due] = history(context, id)
  state(due, "due")
  trigger_loop.pass(context, now: now())
  let assert #(202, replayed) = support.send(context, request)
  assert support.text_of(replayed, "id") == run_id
  let assert [sent] = history(context, id)
  state(sent, "sent")
  assert openapi.at(sent, ["id"]) == openapi.Text(run_id)
  assert saved(context, id).next_at == schedule.next_at
  let assert Some(next) = schedule.next_at
  trigger_loop.pass(context, now: next)
  let assert [cron, manual] = history(context, id)
  state(cron, "sent")
  assert openapi.get(cron, ["id"]) == None
  assert openapi.at(manual, ["id"]) == openapi.Text(run_id)
}

pub fn stop_is_bound_to_the_manual_opening_not_the_live_conversation_or_another_run_test() -> Nil {
  use context <- with_hub
  support.drain(context)
  let session = support.fresh("occupied")
  let first = support.claimed(context, session)
  use id <- make(
    context,
    "local",
    None,
    Some(session),
    triggers.cron("@daily", "UTC"),
  )
  let assert #(202, body) = support.send(context, start(id, "manual"))
  let run_id = support.text_of(body, "id")
  trigger_loop.pass(context, now: now())
  let assert [pending] = history(context, id)
  assert openapi.at(pending, ["turn_state"]) == openapi.Text("queued")
  assert openapi.at(pending, ["can_stop"]) == openapi.Flag(False)
  assert support.send(context, stop(id, run_id))
    == #(409, "{\"error\":\"run_not_started\"}")
  assert support.states(context, session) == [sessions.Running]
  delegation_support.finish(context, first, "Done first.")
  let assert Ok([_, opening]) =
    sessions.read_session(context.turns, session_id: session)
  let #(claim_key, claim) = support.claim_until(context, opening.text, 100)
  let manual =
    support.Turn(
      id: support.text_of(claim, "turn_id"),
      token: support.text_of(claim, "token"),
      claim_key:,
    )
  use another <- make(
    context,
    "local",
    None,
    None,
    triggers.cron("@daily", "UTC"),
  )
  assert support.send(context, stop(another, run_id))
    == #(404, "{\"error\":\"unknown_run\"}")
  let assert [running] = history(context, id)
  assert openapi.at(running, ["can_stop"]) == openapi.Flag(True)
  let assert #(200, stopped) = support.send(context, stop(id, run_id))
  assert support.text_of(stopped, "state") == "stopping"
  let assert #(200, _) =
    support.call(context, manual, manual.token, "stopped", "done", [])
  let assert [ended] = history(context, id)
  assert openapi.at(ended, ["turn_state"]) == openapi.Text("stopped")
  // The retry can arrive after another turn has already taken the conversation.
  let later =
    support.post(
      "/api/v1/sessions/" <> session <> "/messages",
      support.access_token,
      "later",
      [#("text", json.string("A later question."))],
    )
  let assert #(202, _) = support.send(context, later)
  let assert #(200, replayed) = support.send(context, stop(id, run_id))
  assert support.text_of(replayed, "state") == "stopped"
  let assert [sessions.Done(..), sessions.Stopped, sessions.Running] =
    support.states(context, session)
  support.drain(context)
}

pub fn manual_runs_respect_the_team_budget_and_revoked_membership_test() -> Nil {
  use context <- with_hub
  let #(context, owner, person) = browser.company(context, "Owner")
  use admin <- company_people.with_administrator(context.database)
  let team = company_people.team_of(context.database, admin, person)
  use id <- make(
    context,
    person,
    Some(team),
    None,
    triggers.cron("@daily", "UTC"),
  )
  let assert Ok(Nil) =
    usage.set_limit(
      usage.postgres(context.database),
      account: "team/" <> team,
      period: context.period,
      limit_micro: Some(1),
    )
  let assert #(202, body) = ask_as(context, owner, start(id, "allowed"))
  let run_id = support.text_of(body, "id")
  support.drain(context)
  trigger_loop.pass(context, now: now())
  let assert Ok([triggers.Run(outcome: Some(triggers.Sent(name)), ..)]) =
    triggers.history(context.database, person_id: person, id:)
  let assert Ok(session) =
    trigger_loop.heard_in(context, person, Some(team), name)
  let assert Ok([opening]) =
    sessions.read_session(context.turns, session_id: session)
  let #(claim_key, claim) = support.claim_until(context, opening.text, 100)
  let turn =
    support.Turn(
      id: support.text_of(claim, "turn_id"),
      token: support.text_of(claim, "token"),
      claim_key:,
    )
  assert support.call(
      context,
      turn,
      turn.token,
      "model-calls",
      "model",
      support.model_body(support.model),
    )
    == #(409, "{\"error\":\"team_limit_reached\"}")
  let scope = "team/" <> team
  let roles = rights.postgres(context.database)
  let assert Ok(changes) = rights.list_roles(roles, scope:, person: admin)
  let assert Ok(change) =
    list.find(changes, fn(change) { change.member == person })
  let assert Ok(_) =
    rights.change_role(
      roles,
      scope:,
      member: person,
      role: None,
      seen: change.number,
      person: admin,
    )
  let denied = #(404, "{\"error\":\"unknown_team\"}")
  assert ask_as(context, owner, start(id, "after-revoke")) == denied
  assert ask_as(context, owner, stop(id, run_id)) == denied
  assert support.states(context, session) == [sessions.Running]
}

pub fn a_different_person_cannot_start_or_stop_the_owners_run_test() -> Nil {
  use context <- with_hub
  let #(context, other, _) = browser.company(context, "Other")
  use id <- make(
    context,
    people.local_user.id,
    None,
    None,
    triggers.cron("@daily", "UTC"),
  )
  let deny = #(404, "{\"error\":\"unknown_trigger\"}")
  assert ask_as(context, other, start(id, "not-ours")) == deny
  let assert #(202, started) = support.send(context, start(id, "ours"))
  let run_id = support.text_of(started, "id")
  assert ask_as(context, other, stop(id, run_id)) == deny
  let assert [due] = history(context, id)
  state(due, "due")
}

pub fn event_schedules_need_their_payload_and_paused_schedules_cannot_start_test() -> Nil {
  use context <- with_hub
  use event <- make(
    context,
    "local",
    None,
    None,
    triggers.event(triggers.standard, None),
  )
  assert support.send(context, start(event, "event"))
    == #(409, "{\"error\":\"event_payload_required\"}")
  use timed <- make(context, "local", None, None, triggers.once(now() + 3600))
  let assert #(204, _) =
    simulate.request(Put, root <> "/" <> timed <> "/paused")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
    |> simulate.json_body(json.object([#("paused", json.bool(True))]))
    |> support.send(context, _)
  assert support.send(context, start(timed, "paused"))
    == #(409, "{\"error\":\"schedule_paused\"}")
  assert history(context, event) == []
  assert history(context, timed) == []
}

pub fn manual_start_does_not_bypass_conversation_loop_bounds_test() -> Nil {
  use context <- with_hub
  let id = support.fresh("bounded-loop")
  let session = support.fresh("loop-conversation")
  let assert Ok(True) =
    trigger_loops.create(
      context.database,
      id:,
      person_id: "local",
      name: "Bounded loop",
      prompt: "Check for orders",
      conversation: session,
      session_id: session,
      settings: trigger_loops.Settings(1, 1000, 60, 60, None),
      now: now(),
    )
  use <- remove_after(context, "local", id)
  assert support.send(context, start(id, "extra-tick"))
    == #(409, "{\"error\":\"loop_run_not_allowed\"}")
  assert history(context, id) == []
}

pub fn run_now_keeps_chat_reports_in_the_conversation_test() -> Nil {
  use context <- with_hub
  let assert Ok(id) =
    triggers.create(
      context.database,
      person_id: "local",
      draft: triggers.draft(
        None,
        "Report with delivery",
        "Check for orders.",
        None,
        triggers.cron("@daily", "UTC"),
        None,
        triggers.chat_if_news,
      ),
      now: now(),
    )
  use <- remove_after(context, "local", id)
  let assert #(202, _) = support.send(context, start(id, "web"))
  trigger_loop.pass(context, now: now())
  let assert [run] = history(context, id)
  state(run, "sent")
  assert openapi.get(run, ["delivery"]) == None
  assert saved(context, id).report == triggers.chat_if_news
}

pub fn stop_does_not_accept_a_turn_id_as_a_run_id_test() -> Nil {
  use context <- with_hub
  use id <- make(context, "local", None, None, triggers.once(now() + 3600))
  let session = support.fresh("unrelated-session")
  let turn = support.claimed(context, session)
  assert support.send(context, stop(id, turn.id))
    == #(404, "{\"error\":\"unknown_run\"}")
  assert support.states(context, session) == [sessions.Running]
  delegation_support.finish(context, turn, "Unrelated answer.")
}

pub fn run_now_requires_an_idempotency_key_test() -> Nil {
  use context <- with_hub
  use id <- make(context, "local", None, None, triggers.once(now() + 3600))
  let request =
    simulate.request(Post, root <> "/" <> id <> "/runs")
    |> simulate.header("authorization", "Bearer " <> support.access_token)
  assert support.send(context, request)
    == #(422, "{\"error\":\"invalid_idempotency_key\"}")
  assert history(context, id) == []
}

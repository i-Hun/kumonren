//// Rejected automation stays stopped after release, including work that a
//// previous hub prepared but had not delivered yet.

import gleam/http
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleam/time/timestamp
import hub/agent_quarantine
import hub/agent_support
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/goal_support as goal
import hub/openapi
import hub/send_support
import hub/support
import hub/team_board/due
import hub/team_board/shared
import hub/team_board_support.{type World, World} as board
import hub/trigger_loop
import hub/wake_loop
import people
import sessions
import skill_hub
import trigger_wakes
import triggers

pub fn publish(world: World) -> String {
  let name = support.fresh("faulty")
  agent_support.publish(world.database, "company", name, 1, "", "Help.")
  name
}

pub fn change(world: World, name: String, quarantine: Bool) -> Nil {
  let revision = case quarantine {
    True -> 0
    False -> 1
  }
  let assert Ok(_) =
    agent_quarantine.change(
      world.context,
      "company",
      name,
      world.admin,
      "wrong reports",
      revision,
      quarantine,
    )
  Nil
}

fn with_idle_agent(run: fn(World, String, String) -> Nil) -> Nil {
  use world <- board.with_world
  let name = publish(world)
  let session = support.fresh("report")
  let #(turn, _) =
    agent_support.asked(world.context, session, "company/" <> name)
  split.finish(world.context, turn, "Ready")
  run(world, session, name)
}

fn wake(world: World, session: String) -> String {
  let person = people.local_user.id
  let id = support.fresh("wake")
  let assert Ok(Nil) =
    trigger_wakes.add(world.database, id, person, session, person, 7, "ready")
  id
}

fn schedule(world: World, session: String) -> #(String, Int) {
  let person = people.local_user.id
  let draft =
    triggers.draft(
      None,
      "Report",
      "Find late orders",
      Some(session),
      triggers.cron("* * * * *", "UTC"),
      None,
      triggers.kept,
    )
  let #(now, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  let assert Ok(id) =
    triggers.create(world.database, person_id: person, draft:, now: now - 60)
  #(id, now)
}

fn assert_paused(world: World, id: String) -> Nil {
  let person = people.local_user.id
  let assert Ok(found) = triggers.of_person(world.database, person)
  let assert Ok(trigger) = list.find(found, fn(trigger) { trigger.id == id })
  assert trigger.paused
  let assert Ok([run]) =
    triggers.history(world.database, person_id: person, id:)
  assert run.outcome == Some(triggers.Refused("agent_quarantined"))
  let assert Ok(True) = triggers.remove(world.database, person_id: person, id:)
  Nil
}

/// The hub has already read its batch and finished the permission checks.
/// Both quarantine and release commit before its inbox transaction starts.
fn across_quarantine(world: World, session: String, name: String) -> Context {
  Context(
    ..world.context,
    accept_with_choice: fn(target, key, text, sandbox, choice) {
      case target == session {
        True -> {
          change(world, name, True)
          change(world, name, False)
        }
        False -> Nil
      }
      world.context.accept_with_choice(target, key, text, sandbox, choice)
    },
  )
}

pub fn a_prefetched_run_and_an_idle_watch_stay_stopped_after_release_test() -> Nil {
  use world, session, name <- with_idle_agent
  let watch = wake(world, session)
  let #(id, now) = schedule(world, session)
  trigger_loop.pass(across_quarantine(world, session, name), now:)
  assert_paused(world, id)
  assert trigger_wakes.open_for_delivery(world.database, watch) == Ok(False)
  let assert Ok([_]) = sessions.read_session(world.context.turns, session)
  Nil
}

pub fn a_prefetched_wake_stays_stopped_after_release_test() -> Nil {
  use world, session, name <- with_idle_agent
  let watch = wake(world, session)
  let during = across_quarantine(world, session, name)
  wake_loop.pass(during, fn(_, _, _) { Error(wake_loop.Gone) })
  assert trigger_wakes.open_for_delivery(world.database, watch) == Ok(False)
  let assert Ok([_]) = sessions.read_session(world.context.turns, session)
  Nil
}

pub fn release_does_not_start_work_registered_while_the_worker_was_down_test() -> Nil {
  use world, session, name <- with_idle_agent
  change(world, name, True)
  let watch = wake(world, session)
  let #(id, now) = schedule(world, session)
  let assert Ok(_) = triggers.fire(world.database, now:)
  change(world, name, False)
  trigger_loop.pass(world.context, now:)
  assert_paused(world, id)
  assert trigger_wakes.open_for_delivery(world.database, watch) == Ok(False)
  let assert Ok([_]) = sessions.read_session(world.context.turns, session)
  Nil
}

/// Work registered after the operator's sweep still hits the admission fence.
pub fn a_late_trigger_and_wake_are_refused_instead_of_retried_test() -> Nil {
  use world, session, name <- with_idle_agent
  change(world, name, True)
  let watch = wake(world, session)
  let #(id, now) = schedule(world, session)
  trigger_loop.pass(world.context, now:)
  wake_loop.pass(world.context, fn(_, _, _) { Error(wake_loop.Gone) })
  assert_paused(world, id)
  assert trigger_wakes.open_for_delivery(world.database, watch) == Ok(False)
  change(world, name, False)
  let assert Ok([_]) = sessions.read_session(world.context.turns, session)
  Nil
}

/// The card's assignee is generic. Only its conversation selects a registry
/// agent, as it does in a split.
pub fn choose(world: World, task: String, name: String) -> String {
  let assert Ok(session) =
    world.context.conversations.open_team(
      people.local_user.id,
      world.team,
      shared.conversation_name(1, task),
      support.fresh("session"),
    )
  let assert Ok(True) =
    skill_hub.choose_agent(
      world.database,
      conversation: session,
      scope: "company",
      name:,
    )
  session
}

pub fn a_rejected_start_ends_the_attempt_and_consumes_the_schedule_test() -> Nil {
  use world <- board.with_world
  let name = publish(world)
  let scheduled = board.added(world, "Scheduled", "agent")
  let manual = board.added(world, "Manual", "agent")
  let ordinary = board.added(world, "Ordinary", "agent")
  let _ = choose(world, scheduled, name)
  let _ = choose(world, manual, name)
  let at = [#("revision", json.int(0)), #("start_at", json.int(1))]
  let assert #(200, _) = board.act(world, scheduled, "schedule", at)
  let assert #(200, _) = board.act(world, ordinary, "schedule", at)
  change(world, name, True)
  due.pass(world.context)
  let operation =
    openapi.documented(http.Post, "/api/v1/teams/{team}/board/{task}/actions")
  let request =
    support.post(
      board.board_path(world.team) <> "/" <> manual <> "/actions",
      support.access_token,
      support.fresh("k"),
      [
        #("action", json.string("start")),
        #("model", json.string(world.context.model)),
        ..board.at(0)
      ],
    )
  let assert #(409, refusal) = openapi.call(world.context, operation, request)
  assert support.text_of(refusal, "error") == "agent_quarantined"
  assert board.status(world, ordinary) == "running"
  assert goal.messages(world, ordinary) == 1
  change(world, name, False)
  due.pass(world.context)
  assert board.status(world, scheduled) == "blocked"
  assert board.status(world, manual) == "blocked"
  let detail = board.read(world, scheduled)
  assert string.contains(detail, "\"start_at\":null")
  assert string.contains(
    board.text(detail, ["task", "block", "note"]),
    "quarantined",
  )
}

pub fn a_due_card_cannot_outwait_quarantine_while_the_worker_is_down_test() -> Nil {
  scheduled_across_release(False)
}

pub fn a_due_card_fetched_before_quarantine_is_fenced_at_the_inbox_test() -> Nil {
  scheduled_across_release(True)
}

fn scheduled_across_release(in_flight: Bool) -> Nil {
  use world <- board.with_world
  let name = publish(world)
  let bad = board.added(world, "Scheduled", "agent")
  let good = board.added(world, "Sibling", "agent")
  let session = choose(world, bad, name)
  let _ = choose(world, good, publish(world))
  let at = [#("revision", json.int(0)), #("start_at", json.int(1))]
  let assert #(200, _) = board.act(world, bad, "schedule", at)
  let assert #(200, _) = board.act(world, good, "schedule", at)
  let worker = worker_across_release(world, session, name, in_flight)
  due.pass(worker.context)
  due.pass(world.context)
  assert board.status(world, good) == "running"
  assert goal.messages(world, good) == 1
  assert board.status(world, bad) == "blocked"
  let detail = board.read(world, bad)
  assert string.contains(detail, "\"start_at\":null")
  assert string.contains(
    board.text(detail, ["task", "block", "note"]),
    "quarantined",
  )
  assert sessions.read_session(world.context.turns, session)
    == Error(sessions.UnknownSession)

  // A newly requested start after release is not part of that attempt.
  let fresh = board.added(world, "Fresh", "agent")
  let _ = choose(world, fresh, name)
  let assert #(200, _) = board.act(world, fresh, "schedule", at)
  due.pass(world.context)
  assert goal.messages(world, fresh) == 1
}

pub fn release_fences_a_schedule_made_during_quarantine_test() -> Nil {
  use world <- board.with_world
  let name = publish(world)
  let task = board.added(world, "While offline", "agent")
  let session = choose(world, task, name)
  change(world, name, True)
  let at = [#("revision", json.int(0)), #("start_at", json.int(1))]
  let assert #(200, _) = board.act(world, task, "schedule", at)
  change(world, name, False)
  due.pass(world.context)
  assert board.status(world, task) == "blocked"
  assert shared.entries(world.context, session) == Ok([])
}

fn worker_across_release(
  world: World,
  session: String,
  name: String,
  in_flight: Bool,
) -> World {
  case in_flight {
    True -> World(..world, context: across_quarantine(world, session, name))
    False -> {
      change(world, name, True)
      change(world, name, False)
      world
    }
  }
}

pub fn a_goal_between_turns_cannot_outwait_quarantine_test() -> Nil {
  cycle_across_release(False)
}

pub fn an_in_flight_goal_cycle_rechecks_at_the_inbox_after_release_test() -> Nil {
  cycle_across_release(True)
}

fn cycle_across_release(in_flight: Bool) -> Nil {
  use world <- board.with_world
  let name = publish(world)
  let criterion = support.fresh("Criterion")
  let assert #(200, body) = goal.create(world, criterion, [goal.command()])
  let task = board.text(body, ["task", "id"])
  let session = choose(world, task, name)
  let assert #(200, _) = board.act(world, task, "start", board.at(0))
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Draft", goal.exited(1, "red"))
  let #(other, marker) = goal.started(world, [goal.command()])
  let #(sibling, _) = goal.take(world, marker)
  goal.finish(world, sibling, "Draft", goal.exited(1, "red"))
  goal.pass(worker_across_release(world, session, name, in_flight))
  goal.pass(world)
  assert goal.messages(world, other) == 2
  assert board.status(world, task) == "blocked"
  assert string.contains(goal.reason(world, task), "quarantined")
  let assert Ok([_]) = sessions.read_session(world.context.turns, session)
  Nil
}

pub fn a_rejected_goal_cycle_never_restarts_test() -> Nil {
  use world <- board.with_world
  let name = publish(world)
  let criterion = support.fresh("Criterion")
  let assert #(200, body) = goal.create(world, criterion, [goal.command()])
  let task = board.text(body, ["task", "id"])
  let session = choose(world, task, name)
  let assert #(200, _) = board.act(world, task, "start", board.at(0))
  let #(turn, _) = goal.take(world, criterion)
  goal.finish(world, turn, "Draft", goal.exited(1, "red"))
  change(world, name, True)
  goal.pass(world)
  change(world, name, False)
  goal.pass(world)
  assert board.status(world, task) == "blocked"
  assert string.contains(goal.reason(world, task), "quarantined")
  let assert Ok([_]) = sessions.read_session(world.context.turns, session)
  Nil
}

pub fn a_quarantined_executor_refuses_the_split_before_any_part_starts_test() -> Nil {
  use world <- board.with_world
  let name = publish(world)
  let lead = split.lead(world)
  let good = split.part(support.fresh("Good"), "")
  let bad = split.part(support.fresh("Bad"), "company/" <> name)
  change(world, name, True)
  let refused =
    send_support.content(split.split(world.context, lead.turn, [good, bad]))
  assert string.starts_with(refused, "not split:")
  assert string.contains(refused, bad.title)
  assert split.tasks_named(world, good.title) == 0
  assert split.tasks_named(world, bad.title) == 0
  change(world, name, False)
  split.finish(world.context, lead.turn, "Not split")
}

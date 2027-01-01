//// Schedules that have lost their conversation or their team.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/time/timestamp
import hub/company_people
import hub/context.{type Context, Context}
import hub/support
import hub/trigger_loop
import people
import rights
import triggers

const day = 86_400

fn with_hub(run: fn(Context, String) -> Nil) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None) |> support.with_sandboxes
  run(context, company_people.someone(database, "Ann").id)
}

fn now() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds
}

fn made(
  context: Context,
  person: String,
  team: Option(String),
  conversation: Option(String),
  plan: triggers.Plan,
) -> String {
  let draft =
    triggers.draft(team, "Report", "Look", conversation, plan, None, {
      triggers.kept
    })
  let assert Ok(id) =
    triggers.create(
      context.database,
      person_id: person,
      draft:,
      now: now() - 2 * day,
    )
  id
}

fn schedule(context: Context, person: String, id: String) -> triggers.Trigger {
  let assert Ok(all) = triggers.of_person(context.database, person)
  let assert Ok(found) = list.find(all, fn(one) { one.id == id })
  found
}

fn refusals(
  context: Context,
  person: String,
  id: String,
) -> List(Option(triggers.Outcome)) {
  let assert Ok(runs) =
    triggers.history(context.database, person_id: person, id:)
  list.map(runs, fn(run) { run.outcome })
}

/// Every minute, seen by the hub at two different minutes.
fn starts_once(
  context: Context,
  person: String,
  team: Option(String),
  conversation: Option(String),
  code: String,
) -> Nil {
  let plan = triggers.cron("* * * * *", "UTC")
  let id = made(context, person, team, conversation, plan)
  trigger_loop.pass(context, now: now())
  trigger_loop.pass(context, now: now() + 120)
  assert refusals(context, person, id) == [Some(triggers.Refused(code))]
  assert schedule(context, person, id).paused
  // Its person may let it go on, and it is asked again.
  assert triggers.resume(context.database, person, id, now: now() + 120)
    == Ok(Nil)
  trigger_loop.pass(context, now: now() + 240)
  assert list.length(refusals(context, person, id)) == 2
  assert schedule(context, person, id).paused
}

pub fn a_schedule_without_its_conversation_pauses_test() -> Nil {
  use context, person <- with_hub
  let name = Some(support.fresh("gone"))
  starts_once(context, person, None, name, "conversation_gone")
}

pub fn a_schedule_of_a_disabled_person_pauses_test() -> Nil {
  use context, person <- with_hub
  let context =
    Context(..context, may_start: fn(_) { Error(people.PersonDisabled) })
  starts_once(context, person, None, None, "person_disabled")
}

pub fn a_schedule_of_somebody_who_left_the_team_pauses_test() -> Nil {
  use context, person <- with_hub
  starts_once(context, person, Some("nobody"), None, "not_in_team")
}

pub fn no_answer_about_the_team_is_no_refusal_test() -> Nil {
  use context, person <- with_hub
  let plan = triggers.once(now() - 60)
  let id = made(context, person, Some("nobody"), None, plan)
  let conversations = context.conversations
  let silent =
    Context(
      ..context,
      conversations: context.Conversations(..conversations, may_use: fn(_, _) {
        Error(rights.TryAgain)
      }),
    )
  trigger_loop.pass(silent, now: now())
  assert refusals(context, person, id) == [None]
}

/// It can still be run by hand when its person is back in the team.
pub fn a_single_time_that_was_refused_is_finished_and_not_paused_test() -> Nil {
  use context, person <- with_hub
  let plan = triggers.once(now() - day)
  let id = made(context, person, Some("nobody"), None, plan)
  trigger_loop.pass(context, now: now())
  assert refusals(context, person, id)
    == [Some(triggers.Refused("not_in_team"))]
  let after = schedule(context, person, id)
  assert after.next_at == None && !after.paused
}

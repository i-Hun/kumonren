//// The spend permission and the privacy boundary are both on the server.

import audit
import gleam/http.{Get}
import gleam/list
import gleam/option.{None, Some}
import hub/action_log_support as log
import hub/api_session_support as session
import hub/company_people
import hub/context.{type Context, Context}
import hub/support
import hub/team_outcomes
import identity
import storage
import task_assignments
import task_outcomes

pub fn means_use_each_completed_task_once_and_only_acceptances_for_agents_test() -> Nil {
  let completed = fn(id, worker, seconds, answer) {
    let final =
      task_assignments.Attempted(
        1,
        worker,
        None,
        None,
        None,
        answer,
        None,
        None,
        None,
      )
    task_outcomes.Completion(id, seconds, final, [], [])
  }
  let yes = Some(task_assignments.Accepted)
  let month =
    team_outcomes.summarise(
      [
        completed("1", "agent/a", 1800, yes),
        completed("2", "agent/b", 3600, yes),
        completed("3", "agent/c", 7200, yes),
        completed("4", "agent/a", 9000, yes),
        completed("5", "agent/b", 1, None),
        completed("6", "person/a", 3600, None),
        completed("7", "person/b", 7200, None),
        completed("8", "person/c", 10_800, None),
      ],
      fn(_) { Ok(Some(125_000)) },
    )
  let assert Ok(team_outcomes.Month(Some(5), Some(agent), Some(human))) = month
  assert agent.mean_seconds == 5400
  assert human == team_outcomes.Human(3, 7200)
}

fn path(team: String, report: String, baseline: String) -> String {
  "/api/v1/spend/outcomes?team="
  <> team
  <> "&report="
  <> report
  <> "&baseline="
  <> baseline
}

fn get(
  context: Context,
  browser: session.Browser,
  url: String,
) -> #(Int, String) {
  support.send(context, session.ask(browser, Get, url))
}

pub fn only_managers_can_read_and_both_decisions_are_logged_test() -> Nil {
  use db <- support.with_database
  let #(hub, admin, admin_id) = session.company(support.hub(db, None), "Admin")
  use <- company_people.appointed(db, admin_id)
  let #(_, lead, lead_id) = session.company(hub, "Lead")
  let #(_, member, member_id) = session.company(hub, "Member")
  let team = company_people.team_of(db, admin_id, member_id)
  company_people.lead(db, admin_id, team, lead_id)
  let url = path(team, "2024-03", "2023-12")
  let before = log.mark(db)
  let assert #(200, body) = get(hub, lead, url)
  assert get(hub, admin, url) == #(200, body)
  let hidden = #(404, "{\"error\":\"unknown_team\"}")
  assert get(hub, member, url) == hidden
  assert get(hub, lead, path("not-ours", "2024-03", "2023-12")) == hidden
  let entries = log.after(db, before)
  assert log.who(entries)
    == [
      #("spend.read", audit.Person(lead_id), None, audit.Allowed),
      #("spend.read", audit.Person(admin_id), None, audit.Allowed),
      #("spend.read", audit.Person(member_id), None, audit.Denied),
      #("spend.read", audit.Person(lead_id), None, audit.Denied),
    ]
  assert list.map(entries, fn(e) { e.action.target })
    == ["team/" <> team, "team/" <> team, "team", "team"]
  let broken = Context(..hub, record: fn(_) { Error(storage.Unavailable) })
  assert get(broken, lead, url) == #(503, "{\"error\":\"try_again\"}")
}

pub fn only_two_distinct_closed_calendar_months_in_order_test() -> Nil {
  use db <- support.with_database
  let #(context, admin, id) = session.company(support.hub(db, None), "Admin")
  use <- company_people.appointed(db, id)
  let team = company_people.team_of(db, id, id)
  // Precisely midnight UTC at the start of April 2024.
  let hub = Context(..context, clock: identity.clock(fn() { 1_711_929_600 }))
  let url = path(team, "2024-03", "2023-12")
  assert get(hub, admin, url).0 == 200
  let earlier =
    Context(..context, clock: identity.clock(fn() { 1_711_929_599 }))
  assert get(earlier, admin, url).0 == 422
  list.each(
    [
      path(team, "2024-04", "2024-01"),
      path(team, "2024-05", "2024-01"),
      path(team, "2024-03", "2024-03"),
      path(team, "2024-02", "2024-03"),
      path(team, "2024-00", "2023-01"),
      path(team, "2024-02", "2023-13"),
      path(team, "2024-2", "2023-01"),
      path(team, "2024-02-02", "2023-01"),
      path(team, "2024-02", "0000-01"),
      path(team, "2024-02", ""),
      url <> "&report=2024-02",
      url <> "&since=2024-02-15",
      "/api/v1/spend/outcomes?team=" <> team,
    ],
    fn(bad) {
      assert get(hub, admin, bad).0 == 422
    },
  )
}

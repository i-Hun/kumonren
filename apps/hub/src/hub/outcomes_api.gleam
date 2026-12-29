//// GET /spend/outcomes. Accept exactly two disjoint calendar months, never
//// arbitrary windows from which one could subtract an individual's work.

import gleam/json.{type Json}
import gleam/list
import gleam/order
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/context.{type Context}
import hub/outcome_cost
import hub/reply
import hub/spend_api
import hub/spend_report_view as spend
import hub/team_outcomes
import people.{type Person}
import storage
import task_outcomes
import wisp.{type Request, type Response}

pub fn compare(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let query = wisp.get_query(request)
  let current =
    timestamp.from_unix_seconds(context.clock.now())
    |> timestamp.to_rfc3339(calendar.utc_offset)
    |> string.slice(0, 7)
  case
    list.length(query),
    list.key_find(query, "team"),
    list.key_find(query, "report"),
    list.key_find(query, "baseline")
  {
    3, Ok(team), Ok(report), Ok(baseline) if team != "" -> {
      case
        valid(baseline)
        && valid(report)
        && string.compare(baseline, report) == order.Lt
        && string.compare(report, current) == order.Lt
      {
        False -> reply.problem("invalid_comparison", 422)
        True -> {
          case read(context, person, team, report, baseline) {
            Ok(#(after, before)) ->
              reply.ok(
                [
                  #("report", json_month(report, after)),
                  #("baseline", json_month(baseline, before)),
                ],
                200,
              )
            Error(reason) -> spend_api.refuse_report(reason)
          }
        }
      }
    }
    _, _, _, _ -> reply.problem("invalid_comparison", 422)
  }
}

fn valid(month: String) -> Bool {
  !string.starts_with(month, "0000")
  && result.is_ok(timestamp.parse_rfc3339(month <> "-01T00:00:00Z"))
}

fn read(
  context: Context,
  person: Person,
  team: String,
  report: String,
  baseline: String,
) -> Result(#(team_outcomes.Month, team_outcomes.Month), spend.Failure) {
  use _ <- result.try(spend.authorize(context, person, spend.Team(team)))
  let board = "team/" <> team
  use after <- result.try(
    month(context, board, report) |> result.map_error(spend.Database),
  )
  use before <- result.map(
    month(context, board, baseline) |> result.map_error(spend.Database),
  )
  #(after, before)
}

fn month(
  context: Context,
  board: String,
  month: String,
) -> Result(team_outcomes.Month, storage.Failure) {
  use tasks <- result.try(task_outcomes.read(context.database, board, month))
  team_outcomes.summarise(tasks, outcome_cost.mean(context, board, _))
}

fn json_month(name: String, month: team_outcomes.Month) -> Json {
  json.object([
    #("month", json.string(name)),
    #("agent_done", json.nullable(month.agent_done, json.int)),
    #(
      "accepted",
      json.nullable(month.accepted, fn(group) {
        json.object([
          #("count", json.int(group.count)),
          #("first_pass_share", json.float(group.first_pass_share)),
          #("send_backs", json.int(group.send_backs)),
          #("mean_seconds", json.int(group.mean_seconds)),
          #("mean_cost_micro", json.nullable(group.mean_cost_micro, json.int)),
        ])
      }),
    ),
    #(
      "human",
      json.nullable(month.human, fn(group) {
        json.object([
          #("count", json.int(group.count)),
          #("mean_seconds", json.int(group.mean_seconds)),
        ])
      }),
    ),
  ])
}

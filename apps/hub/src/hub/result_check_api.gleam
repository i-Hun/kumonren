//// Who can check the result of a new card on this board, for the form that
//// adds one: the options, why one is not there, what holds without a choice,
//// and the agents that may verify or review.

import audit
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/access
import hub/agent_access
import hub/autonomy
import hub/ceiling
import hub/context.{type Context}
import hub/skill_replies
import hub/team_board/result_check.{type Choice} as check
import hub/team_board/shared.{type Board}
import people.{type Person}
import wisp.{type Request, type Response}

pub fn read(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  let actor = audit.Person(person.id)
  case values {
    [] -> answer(shared.personal(context, person.id, actor), person)
    [team] -> {
      use <- access.require_member(context, person, team)
      use context <- ceiling.on_team(context, team)
      answer(shared.new(context, team, actor), person)
    }
    _ -> wisp.not_found()
  }
}

fn answer(board: Board, person: Person) -> Response {
  let context = board.context
  skill_replies.answer_about("unknown_session", {
    // An installation that compares reports has no other agent.
    use found <- result.map(case context.reports {
      [] -> agent_access.cards(context, person.id, shared.team_of(board))
      _ -> Ok([])
    })
    let agents =
      list.filter(found, fn(card) { card.may_invoke })
      |> list.map(fn(card) { card.agent.scope <> "/" <> card.agent.name })
    [
      #("default", word(check.default(board))),
      #("options", json.array(check.choices, option(board, _, agents))),
      #("agents", json.array(agents, json.string)),
      #(
        "person_accepts",
        json.bool(autonomy.needs_acceptance(context.autonomy)),
      ),
    ]
  })
}

fn option(board: Board, choice: Choice, agents: List(String)) -> Json {
  let reason = case check.unavailable(board, choice) {
    Some(check.AcceptanceRequired) -> Some("acceptance_required")
    Some(check.OnlyOnTeamBoards) -> Some("team_boards_only")
    Some(check.NeedsFullAutonomy) -> Some("full_autonomy_required")
    None if choice == check.ByAgent && agents == [] -> Some("no_agents")
    None -> None
  }
  json.object([
    #("by", word(choice)),
    #("reason", json.nullable(reason, json.string)),
  ])
}

fn word(choice: Choice) -> Json {
  json.string(case choice {
    check.ByNobody -> "nobody"
    check.ByAutomatic -> "automatic"
    check.ByAgent -> "agent"
    check.ByPerson -> "person"
  })
}

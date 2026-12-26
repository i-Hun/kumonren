//// What the web interface needs about agents that people wrote (ADR-0059):
//// those that a person may choose for a conversation, and what one of a scope
//// can name in `tools` and `skills`. Neither list gives a right: a turn is
//// checked when it runs.

import gleam/bool
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/reply
import hub/skill_replies
import hub/skills.{Skill}
import mcp_hub
import people.{type Person}
import rights
import skill_hub
import wisp.{type Request, type Response}

/// The agents for a new conversation with the own agent of the person, or with
/// the one of the team that the query names.
pub fn index(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let team =
    skill_replies.query(request, "team")
    |> option.map(fn(name) { "team/" <> name })
  skill_replies.answer_about("unknown_team", {
    use Nil <- result.try(case team {
      None -> Ok(Nil)
      Some(scope) -> skills.may(context, person.id, rights.Use, scope)
    })
    // An installation that compares reports has no other agent.
    use found <- result.map(case context.reports {
      [] -> in_use(context, person.id, team, agents: True)
      _ -> Ok([])
    })
    [#("agents", json.array(found, agent_json))]
  })
}

/// What an agent of the scope that the query names can work with, for whoever
/// writes there. A personal agent works with all that its person may use, the
/// agent of a team with that of the team and the company.
pub fn parts(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use scope <- with_scope(request)
  let team = case scope {
    "personal/" <> _ -> None
    _ -> Some(scope)
  }
  case
    skills.may(context, person.id, rights.Write, scope)
    |> result.try(fn(_) { skills.working(context, person.id, team) })
  {
    Error(stop) -> skill_replies.answer_about("unknown_scope", Error(stop))
    Ok(scopes) -> {
      let report = fn(problem) { wisp.log_error("mcp catalog: " <> problem) }
      let listed = case context.mcp {
        None -> Ok([])
        Some(mcp) -> mcp_hub.list_tools(mcp.catalog, scopes:, report:)
      }
      case listed {
        Error(refusal) if refusal == mcp_hub.CatalogUnavailable ->
          reply.problem("try_again", 503)
        Error(_) -> reply.defect("agent parts: the catalog cannot be read")
        Ok(tools) ->
          skill_replies.answer({
            use found <- result.map(in_use(
              context,
              person.id,
              team,
              agents: False,
            ))
            let tools =
              list.map(tools, fn(tool) {
                part(tool.reference, tool.description)
              })
            [
              #(
                "tools",
                json.preprocessed_array(list.append(hub_tools(), tools)),
              ),
              #(
                "skills",
                json.array(found, fn(skill) {
                  part(skill.scope <> "/" <> skill.name, skill.description)
                }),
              ),
            ]
          })
      }
    }
  }
}

fn with_scope(request: Request, next: fn(String) -> Response) -> Response {
  case skill_replies.query(request, "scope") {
    Some(scope) -> next(scope)
    None -> reply.problem("missing_scope", 422)
  }
}

/// The agents or the skills in use that work in a conversation of this person
/// with the own agent, or with the one of a team.
fn in_use(
  context: Context,
  person: String,
  team: Option(String),
  agents agents: Bool,
) -> Result(List(skill_hub.Found), skills.Stop) {
  use scopes <- result.try(skills.working(context, person, team))
  use found <- result.map(
    skill_hub.find_skills(
      skill_hub.postgres(context.db),
      scopes:,
      label: skills.in_use,
      words: "",
    )
    |> result.map_error(Skill),
  )
  use one <- list.filter(found)
  use <- bool.guard(one.agent != agents, False)
  skills.vouched(one.scope, person, team)
}

fn hub_tools() -> List(Json) {
  list.map(skill_hub.hub_tools, fn(name) {
    part(name, case name {
      "ask" -> "Asks the person a question."
      "sandbox" -> "Files and commands."
      "send" -> "Sends a text to the receiver that the operator set up."
      "split_task" -> "Splits work into tasks of the board of the team."
      _ -> ""
    })
  })
}

fn part(name: String, description: String) -> Json {
  json.object([
    #("name", json.string(name)),
    #("description", json.string(description)),
  ])
}

fn agent_json(found: skill_hub.Found) -> Json {
  json.object([
    #("agent", json.string(found.scope <> "/" <> found.name)),
    #("name", json.string(found.name)),
    #("scope", json.string(found.scope)),
    #("description", json.string(found.description)),
  ])
}

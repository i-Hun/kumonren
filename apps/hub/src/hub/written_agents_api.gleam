//// What the web interface needs about agents that people wrote:
//// those that a person may choose for a conversation, what one of a scope can
//// name in `tools` and `skills`, and the templates that one can start from.
//// No list gives a right: a turn is checked when it runs.

import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/access
import hub/agent_access
import hub/agent_templates.{type Template}
import hub/context.{type Context}
import hub/media_tools
import hub/reply
import hub/skill_replies
import hub/skills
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
      [] -> agent_access.cards(context, person.id, team)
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
  use team, tools <- with_servers(context, person, scope)
  skill_replies.answer({
    use found <- result.map(skills.list_working(
      context,
      person.id,
      team,
      agents: False,
    ))
    let tools =
      list.map(tools, fn(tool) { part(tool.reference, tool.description) })
    [
      #("tools", json.preprocessed_array(list.append(hub_tools(team), tools))),
      #(
        "skills",
        json.array(found, fn(skill) {
          part(skill.scope <> "/" <> skill.name, skill.description)
        }),
      ),
    ]
  })
}

/// The templates for an agent of the scope that the query names, for whoever
/// writes there. Each text carries the name of the query, or that of the
/// template, and says which of its tools are not here.
pub fn templates(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use scope <- with_scope(request)
  use team, tools <- with_servers(context, person, scope)
  let here =
    list.append(
      installed(context, team),
      list.map(tools, fn(tool) { tool.reference }),
    )
  let name = skill_replies.query(request, "name")
  skill_replies.answer(
    Ok([
      #(
        "templates",
        json.array(agent_templates.all(), template_json(_, name, here)),
      ),
    ]),
  )
}

/// Hands `next` the team of the scope, if it is not personal, and the tools of
/// the servers that an agent there can name. Only for whoever writes there.
fn with_servers(
  context: Context,
  person: Person,
  scope: String,
  next: fn(Option(String), List(mcp_hub.ListedTool)) -> Response,
) -> Response {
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
        Ok(tools) -> next(team, tools)
      }
    }
  }
}

/// The tools of the hub that a turn of an agent can get in this installation.
fn installed(context: Context, team: Option(String)) -> List(String) {
  let sandbox = option.is_some(access.sandbox(context))
  use tool <- list.filter(tools_for(team))
  case tool {
    "sandbox" -> sandbox
    "send" -> option.is_some(context.send)
    "generate_image" | "generate_video" | "watch_video" ->
      list.contains(media_tools.offered(context.media), tool)
    "ask_agent" -> option.is_some(context.provider) && context.reports == []
    "split_task" -> sandbox
    _ -> True
  }
}

fn template_json(
  template: Template,
  name: Option(String),
  here: List(String),
) -> Json {
  let name = option.unwrap(name, template.name)
  json.object([
    #("name", json.string(template.name)),
    #("description", json.string(template.description)),
    #("text", json.string(agent_templates.text(template, name))),
    #(
      "missing",
      json.array(agent_templates.missing(template, here), json.string),
    ),
  ])
}

fn with_scope(request: Request, next: fn(String) -> Response) -> Response {
  case skill_replies.query(request, "scope") {
    Some(scope) -> next(scope)
    None -> reply.problem("missing_scope", 422)
  }
}

fn tools_for(team: Option(String)) -> List(String) {
  case team {
    None -> skill_hub.hub_tools
    Some(_) ->
      list.filter(skill_hub.hub_tools, fn(tool) {
        tool != "recall" && tool != "remember"
      })
  }
}

fn hub_tools(team: Option(String)) -> List(Json) {
  list.map(tools_for(team), fn(name) {
    part(name, case name {
      "ask" -> "Asks the person a question."
      "ask_agent" ->
        "Consults a published team agent from a personal conversation."
      "generate_image" ->
        "Makes images with the server that the operator set up."
      "generate_video" ->
        "Makes videos with the server that the operator set up."
      "watch_video" ->
        "Answers questions about videos of the conversation with the server that the operator set up."
      "recall" -> "Searches this personal agent's own memory by words."
      "remember" -> "Keeps a record in this personal agent's own memory."
      "sandbox" -> "Files and commands."
      "send" -> "Sends a text to the receiver that the operator set up."
      "split_task" -> "Splits work into tasks that run in parallel."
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

fn agent_json(card: agent_access.Card) -> Json {
  let found = card.agent
  json.object([
    #("may_invoke", json.bool(card.may_invoke)),
    #("may_edit", json.bool(card.may_edit)),
    #("retired", json.bool(card.retired)),
    #("agent", json.string(found.scope <> "/" <> found.name)),
    #("name", json.string(found.name)),
    #("scope", json.string(found.scope)),
    #("description", json.string(found.description)),
  ])
}

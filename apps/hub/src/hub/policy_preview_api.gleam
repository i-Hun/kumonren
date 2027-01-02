//// The preview of a change of the permission rules in the public API:
//// an administrator sends the changes and reads what they would
//// decide. Nothing is changed. The reading is in the action log.

import approval_rules
import audit
import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/autonomy.{type Autonomy}
import hub/context.{type Context}
import hub/gateway
import hub/mcp_servers_api
import hub/policy_decision
import hub/policy_examples
import hub/policy_preview.{type Draft, type Preview}
import hub/record
import hub/reply
import mcp_hub
import mcp_preview
import people.{type Person}
import rights
import wisp.{type Request, type Response}

const action = "policy.previewed"

const target = "approval-rule"

/// A server of the draft as the request names it. `teams` is `None` to leave it
/// as it is.
type Wanted {
  Wanted(
    name: String,
    on: Option(Bool),
    teams: Option(Option(List(String))),
    text: Option(String),
  )
}

type Asked {
  Asked(
    autonomy: Option(String),
    rules: List(approval_rules.Rule),
    servers: List(Wanted),
    examples: List(policy_decision.Example),
  )
}

pub fn run(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use body <- wisp.require_json(request)
  case decode.run(body, asked()) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(asked) -> {
      use <- administrator(context, person)
      case draft(context, person, asked) {
        Error(response) -> response
        Ok(draft) -> preview(context, person, draft)
      }
    }
  }
}

fn preview(context: Context, person: Person, draft: Draft) -> Response {
  case policy_preview.run(context, draft, person.id) {
    Error(policy_preview.Invalid(field)) ->
      reply.problem("invalid_" <> field, 422)
    Error(policy_preview.Undecided(policy_decision.Unread)) ->
      reply.problem("try_again", 503)
    Error(policy_preview.Undecided(policy_decision.Broken(detail))) ->
      reply.defect("policy preview: " <> detail)
    Ok(found) ->
      case context.record(entry(person, audit.Allowed)) {
        Ok(Nil) -> reply.ok(fields(found), 200)
        Error(_) -> reply.problem("try_again", 503)
      }
  }
}

fn administrator(
  context: Context,
  person: Person,
  next: fn() -> Response,
) -> Response {
  let store = rights.postgres(context.database)
  case rights.require_administrator(store, person: person.id) {
    Ok(Nil) -> next()
    Error(refusal) if refusal == rights.Denied -> {
      record.keep(context, entry(person, audit.Denied))
      reply.problem("forbidden", 403)
    }
    Error(refusal) if refusal == rights.TryAgain ->
      reply.problem("try_again", 503)
    Error(refusal) ->
      reply.defect("policy preview: " <> string.inspect(refusal))
  }
}

fn entry(person: Person, outcome: audit.Outcome) -> audit.Action {
  record.action(audit.Person(person.id), None, action, target, outcome)
}

fn draft(
  context: Context,
  person: Person,
  asked: Asked,
) -> Result(Draft, Response) {
  let invalid = fn(field) { reply.problem("invalid_" <> field, 422) }
  use level <- result.try(case asked.autonomy {
    None -> Ok(None)
    Some(word) ->
      autonomy.read(fn(_) { Some(word) })
      |> result.map(Some)
      |> result.replace_error(invalid("autonomy"))
  })
  let names = list.map(asked.servers, fn(server) { server.name })
  use <- bool.guard(
    list.unique(names) != names || !list.all(names, mcp_hub.valid_server_name),
    Error(invalid("servers")),
  )
  use servers <- result.map(
    list.try_map(asked.servers, change(context, person, _)),
  )
  policy_preview.Draft(
    autonomy: level,
    rules: asked.rules,
    servers:,
    examples: asked.examples,
  )
}

/// The text and the teams are checked as a change of the server checks them.
fn change(
  context: Context,
  person: Person,
  wanted: Wanted,
) -> Result(mcp_preview.Change, Response) {
  let invalid = fn(field) { reply.problem("invalid_" <> field, 422) }
  use <- bool.guard(
    option.map(wanted.text, fn(text) {
      gateway.hides(text) || !mcp_preview.readable(text)
    })
      == Some(True),
    Error(invalid("text")),
  )
  use audience <- result.map(case wanted.teams {
    None -> Ok(None)
    Some(teams) ->
      mcp_servers_api.audience(context, person, teams)
      |> result.map(Some)
      |> result.map_error(mcp_servers_api.refuse)
  })
  let switch =
    option.map(wanted.on, fn(on) {
      case on {
        True -> mcp_hub.on
        False -> mcp_hub.off
      }
    })
  mcp_preview.Change(name: wanted.name, switch:, audience:, text: wanted.text)
}

fn asked() -> Decoder(Asked) {
  let rule = {
    use tool <- decode.field("tool", decode.string)
    use approvers <- decode.field("approvers", decode.list(decode.string))
    decode.success(approval_rules.Rule(tool:, approvers:))
  }
  let server = {
    use name <- decode.field("name", decode.string)
    use on <- maybe("on", decode.bool)
    use teams <- decode.optional_field(
      "teams",
      None,
      decode.optional(decode.list(decode.string)) |> decode.map(Some),
    )
    use text <- maybe("text", decode.string)
    decode.success(Wanted(name:, on:, teams:, text:))
  }
  let example = {
    use person <- decode.field("person", decode.string)
    use team <- maybe("team", decode.string)
    use tool <- decode.field("tool", decode.string)
    let team = option.map(team, string.append("team/", _))
    decode.success(policy_decision.Example(person:, team:, tool:))
  }
  use autonomy <- maybe("autonomy", decode.string)
  use rules <- decode.optional_field("rules", [], decode.list(rule))
  use servers <- decode.optional_field("servers", [], decode.list(server))
  use examples <- decode.optional_field("examples", [], decode.list(example))
  decode.success(Asked(autonomy:, rules:, servers:, examples:))
}

/// A field that may be left out or be null.
fn maybe(
  name: String,
  decoder: Decoder(a),
  next: fn(Option(a)) -> Decoder(b),
) -> Decoder(b) {
  decode.optional_field(name, None, decode.optional(decoder), next)
}

fn fields(preview: Preview) -> List(#(String, Json)) {
  let level = fn(level: Autonomy) { json.string(autonomy.text(level)) }
  [
    #("revision", json.string(preview.revision)),
    #(
      "autonomy",
      json.object([
        #("current", level(preview.current)),
        #("draft", level(preview.drafted)),
      ]),
    ),
    #("rows", json.array(preview.rows, row(_, preview.names))),
    #("gaps", json.array(preview.gaps, gap)),
  ]
}

fn row(row: policy_preview.Row, names: Dict(String, String)) -> Json {
  let policy_preview.Row(example:, changed:, before:, after:) = row
  json.object([
    #(
      "person",
      json.nullable(option.map(example, fn(e) { e.person }), person_json(
        _,
        names,
      )),
    ),
    #(
      "team",
      json.nullable(
        option.then(example, fn(e) { e.team })
          |> option.map(string.replace(_, "team/", "")),
        json.string,
      ),
    ),
    #("tool", json.nullable(option.map(example, fn(e) { e.tool }), json.string)),
    #("changed", json.bool(changed)),
    #("before", decision(before, names)),
    #("after", decision(after, names)),
  ])
}

fn person_json(id: String, names: Dict(String, String)) -> Json {
  json.object([
    #("id", json.string(id)),
    #("name", json.string(dict.get(names, id) |> result.unwrap(id))),
  ])
}

fn decision(
  decision: policy_decision.Decision,
  names: Dict(String, String),
) -> Json {
  json.object([
    #("decision", json.string(verdict(decision.verdict))),
    #("reason", json.string(reason(decision.reason))),
    #("approvers", json.array(decision.approvers, person_json(_, names))),
    #(
      "missing",
      json.array(decision.missing, fn(missing) {
        json.string(case missing {
          policy_decision.Address -> "address"
          policy_decision.CallCount -> "call_count"
          policy_decision.Connection -> "connection"
          policy_decision.SignIn -> "sign_in"
          policy_decision.NoApprover -> "no_approver"
        })
      }),
    ),
  ])
}

fn verdict(verdict: policy_decision.Verdict) -> String {
  case verdict {
    policy_decision.Allow -> "allow"
    policy_decision.Ask -> "ask"
    policy_decision.Deny -> "deny"
  }
}

fn reason(reason: policy_decision.Reason) -> String {
  case reason {
    policy_decision.ByMark -> "mark"
    policy_decision.ByLevel -> "level"
    policy_decision.ByPerson -> "person"
    policy_decision.ByTeam -> "team"
    policy_decision.ByRule -> "rule"
    policy_decision.ShutOut -> "shut_out"
    policy_decision.NotInTeam -> "not_in_team"
    policy_decision.NoServer -> "no_server"
    policy_decision.NotForThem -> "not_for_them"
    policy_decision.NoTool -> "no_tool"
    policy_decision.Unreadable -> "unreadable"
  }
}

fn gap(gap: policy_examples.Gap) -> Json {
  let #(name, tool) = case gap {
    policy_examples.NoToolServers -> #("no_tool_servers", None)
    policy_examples.NoRecentCalls -> #("no_recent_calls", None)
    policy_examples.UnknownTool(tool) -> #("unknown_tool", Some(tool))
  }
  json.object([
    #("gap", json.string(name)),
    #("tool", json.nullable(tool, json.string)),
  ])
}

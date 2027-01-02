//// What a change of the permission rules would decide, without making it.
//// It asks the rules and the catalog that a call asks, only reads,
//// and takes no argument of any call.

import api_keys
import approval_rules.{type Rule}
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/dict.{type Dict}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/autonomy.{type Autonomy}
import hub/call_standing
import hub/context.{type Context, Context, McpTools}
import hub/policy_decision.{
  type Decision, type Example, type Presence, Away, Decision, Here, Out, Policy,
  Unread,
}
import hub/policy_examples.{type Gap, NoToolServers}
import hub/team_roles
import mcp_hub
import mcp_preview
import people
import rights

const company = "company"

/// The most rules and servers of one preview.
const rules_limit = 200

const servers_limit = 50

/// The changes to preview. A rule without approvers takes the rule away.
/// Without examples the last calls are the examples.
pub type Draft {
  Draft(
    autonomy: Option(Autonomy),
    rules: List(Rule),
    servers: List(mcp_preview.Change),
    examples: List(Example),
  )
}

/// `example` is `None` for a server that the reader may not see. `changed`:
/// the decision, who is asked or what is missing differs.
pub type Row {
  Row(
    example: Option(Example),
    changed: Bool,
    before: Decision,
    after: Decision,
  )
}

pub type Preview {
  Preview(
    /// Of the rules that `before` is about.
    revision: String,
    current: Autonomy,
    drafted: Autonomy,
    rows: List(Row),
    gaps: List(Gap),
    names: Dict(String, String),
  )
}

pub type Stop {
  Invalid(field: String)
  Undecided(policy_decision.Unknown)
}

type Person {
  Person(name: String, presence: Presence)
}

/// The preview for `viewer`, an administrator: the caller has checked that.
pub fn run(
  context: Context,
  draft: Draft,
  viewer: String,
) -> Result(Preview, Stop) {
  use <- bool.guard(
    list.length(draft.rules) > rules_limit,
    Error(Invalid("rules")),
  )
  use <- bool.guard(
    list.length(draft.servers) > servers_limit,
    Error(Invalid("servers")),
  )
  use rules <- result.try(
    approval_rules.list(context.database)
    |> result.replace_error(Undecided(Unread)),
  )
  use everybody <- result.try(
    people.everybody(context.people)
    |> result.replace_error(Undecided(Unread)),
  )
  let names = team_roles.names(everybody)
  let known =
    list.map(everybody, fn(one) {
      let presence = case one.status {
        people.Active -> Here
        people.MustSignIn -> Away
        people.Waiting | people.Disabled -> Out
      }
      let name = dict.get(names, one.person.id) |> result.unwrap("")
      #(one.person.id, Person(name, presence))
    })
    |> dict.from_list
  // The local user and the principal of a key of a team are in no company.
  let presence = fn(id) {
    case dict.get(known, id) {
      Ok(person) -> person.presence
      Error(Nil) ->
        case
          access.is_local(id) || result.is_ok(api_keys.key_of_principal(id))
        {
          True -> Here
          False -> Out
        }
    }
  }
  let level = option.unwrap(draft.autonomy, context.autonomy)
  use store <- result.try(case context.mcp {
    None -> Ok(None)
    Some(_) ->
      mcp_preview.snapshot(mcp_hub.catalog(context.database))
      |> result.map(Some)
      |> result.replace_error(Undecided(Unread))
  })
  use viewer_scopes <- result.try(
    rights.scopes(
      rights.postgres(context.database),
      person: viewer,
      action: rights.Use,
    )
    |> result.replace_error(Undecided(Unread)),
  )
  use servers <- result.try(servers_in(context, store, [company]))
  use seen <- result.try(servers_in(context, store, viewer_scopes))
  use Nil <- result.try(publishable(store, servers, draft.servers))
  let tools_of = fn(server) {
    policy_examples.tools_of(seen, draft.servers, server)
  }
  let managed = list.map(seen, fn(server) { server.name })
  let added =
    list.filter_map(draft.servers, fn(change) {
      case list.contains(managed, change.name), change.text {
        False, Some(_) -> Ok(change.name)
        _, _ -> Error(Nil)
      }
    })
  // The servers that the draft and the request may be about. Any other one is
  // treated like one that is not there, so that nobody can ask about it.
  let visible = fn(tool) {
    !of_server(tool)
    || list.contains(
      list.append(managed, added),
      policy_decision.server_of(tool),
    )
  }
  let rules_draft = list.filter(draft.rules, fn(rule) { visible(rule.tool) })
  use new_rules <- result.try(
    drafted_rules(rules, draft.rules, visible, fn(id) {
      id == approval_rules.automatic
      || { presence(id) == Here && dict.has_key(known, id) }
    }),
  )
  let now = Policy(context.autonomy, rules, store)
  let then =
    Policy(
      level,
      new_rules,
      option.map(store, mcp_preview.drafted(_, draft.servers)),
    )
  use found <- result.try(
    policy_examples.examples(
      context,
      policy_examples.Draft(
        rules: rules_draft,
        servers: draft.servers,
        examples: draft.examples,
        level_changes: level != context.autonomy,
      ),
      viewer,
      tools_of,
      fn(example) { presence(example.person) != Out && visible(example.tool) },
    )
    |> result.map_error(fn(stop) {
      case stop {
        policy_examples.NotExamples -> Invalid("examples")
        policy_examples.Undecided(why) -> Undecided(why)
      }
    }),
  )
  let callers =
    list.append(list.map(found.recent, fn(call) { call.0 }), found.named)
    |> list.map(fn(example) { example.person })
    |> list.unique
    |> list.filter(fn(person) { presence(person) != Out })
  use standings <- result.try(
    call_standing.read(
      context,
      people: callers,
      conversations: list.map(found.recent, fn(call) { call.1 }) |> list.unique,
    )
    |> result.replace_error(Undecided(Unread)),
  )
  use context <- result.try(knowing(context, callers))
  // What both sides say: the draft under the limits that hold now.
  let decide = fn(policy, standing, example: Example) {
    let #(governed, policy) = policy_decision.governed(policy, standing)
    let scopes = dict.get(standings.scopes, example.person) |> result.unwrap([])
    policy_decision.decide(context, policy, governed, presence, scopes, example)
    |> result.map_error(Undecided)
  }
  // A recent call of somebody else on a server that the reader may not see has
  // no names. The draft cannot be about it.
  use recent <- result.try(
    list.try_map(found.recent, fn(call) {
      let #(example, conversation) = call
      let server = policy_decision.server_of(example.tool)
      let managed = !of_server(example.tool) || list.contains(managed, server)
      let shown = managed || example.person == viewer
      let added = list.contains(added, server)
      use standing <- result.try(
        dict.get(standings.conversations, conversation)
        |> result.replace_error(Undecided(Unread)),
      )
      use before <- result.try(decide(now, standing, example))
      use after <- result.map(case added && !managed {
        True -> Ok(before)
        False -> decide(then, standing, example)
      })
      row(example, before, after, shown)
    })
    // Conversations that decide the same are one row.
    |> result.map(list.unique),
  )
  use named <- result.map(
    list.try_map(found.named, fn(example) {
      let standing = case example.team {
        Some(team) -> call_standing.of_team(standings, team)
        None -> call_standing.of_person(standings, example.person)
      }
      use before <- result.try(decide(now, standing, example))
      use after <- result.map(decide(then, standing, example))
      row(example, before, after, True)
    }),
  )
  let gaps =
    list.flatten([
      case context.mcp {
        None -> [NoToolServers]
        Some(_) -> []
      },
      found.gaps,
      policy_examples.unknown(draft.rules, tools_of),
    ])
  Preview(
    revision: revision(context.autonomy, rules, servers),
    current: context.autonomy,
    drafted: level,
    rows: list.append(recent, named),
    gaps:,
    names: dict.map_values(known, fn(_, person) { person.name }),
  )
}

/// Every reader may ask about the tools of the hub itself.
fn of_server(tool: String) -> Bool {
  tool != policy_decision.send && !policy_decision.is_browser(tool)
}

/// A new server needs a text and a name that no other scope has.
fn publishable(
  store: Option(mcp_hub.Catalog),
  servers: List(mcp_hub.ScopeServer),
  changes: List(mcp_preview.Change),
) -> Result(Nil, Stop) {
  use Nil, change <- list.try_fold(changes, Nil)
  let there = list.any(servers, fn(server) { server.name == change.name })
  case there, change.text, store {
    True, _, _ -> Ok(Nil)
    False, Some(_), Some(store) ->
      case mcp_preview.taken(store, change.name) {
        Ok(False) -> Ok(Nil)
        Ok(True) -> Error(Invalid("servers"))
        Error(_) -> Error(Undecided(Unread))
      }
    False, _, _ -> Error(Invalid("servers"))
  }
}

/// The rules with the changes of the draft, checked as a write checks them.
/// Only a change that `applies` is made.
fn drafted_rules(
  rules: List(Rule),
  changes: List(Rule),
  applies: fn(String) -> Bool,
  may_be_named: fn(String) -> Bool,
) -> Result(List(Rule), Stop) {
  let named = list.map(changes, fn(change) { change.tool })
  use <- bool.guard(list.unique(named) != named, Error(Invalid("rules")))
  use written <- result.map(
    list.try_map(changes, fn(change) {
      use <- bool.guard(
        !approval_rules.is_tool(change.tool),
        Error(Invalid("tool")),
      )
      use <- bool.guard(change.approvers == [], Ok(#(change.tool, None)))
      use <- bool.guard(
        !list.all(change.approvers, may_be_named),
        Error(Invalid("approvers")),
      )
      approval_rules.checked(change)
      |> result.map(fn(rule) { #(rule.tool, Some(rule)) })
      |> result.replace_error(Invalid("approvers"))
    }),
  )
  let made = list.filter(written, fn(change) { applies(change.0) })
  list.filter(rules, fn(rule) { list.key_find(made, rule.tool) == Error(Nil) })
  |> list.append(
    list.filter_map(made, fn(change) { option.to_result(change.1, Nil) }),
  )
}

fn servers_in(
  context: Context,
  store: Option(mcp_hub.Catalog),
  scopes: List(String),
) -> Result(List(mcp_hub.ScopeServer), Stop) {
  case context.mcp, store {
    Some(mcp), Some(store) ->
      mcp_hub.servers_of(store, mcp.keys, scopes:)
      |> result.map_error(fn(refusal) {
        Undecided(policy_decision.catalog_stop(refusal))
      })
    _, _ -> Ok([])
  }
}

/// The context with the connections of these people, read once.
fn knowing(context: Context, people: List(String)) -> Result(Context, Stop) {
  case context.mcp {
    None -> Ok(context)
    Some(mcp) ->
      mcp_preview.knowing(mcp.keys, people)
      |> result.map(fn(keys) {
        Context(..context, mcp: Some(McpTools(..mcp, keys:)))
      })
      |> result.replace_error(Undecided(Unread))
  }
}

fn row(
  example: Example,
  before: Decision,
  after: Decision,
  shown: Bool,
) -> Row {
  let changed =
    before.verdict != after.verdict
    || before.approvers != after.approvers
    || before.missing != after.missing
  case shown {
    True -> Row(Some(example), changed, before, after)
    False -> Row(None, changed, hidden(before), hidden(after))
  }
}

/// The names of people stay out too.
fn hidden(decision: Decision) -> Decision {
  Decision(..decision, approvers: [], missing: [])
}

fn revision(
  level: Autonomy,
  rules: List(Rule),
  servers: List(mcp_hub.ScopeServer),
) -> String {
  let servers =
    list.map(servers, fn(server) {
      #(server.name, server.switch, server.audience, server.text)
    })
  string.inspect(#(level, rules, servers))
  |> bit_array.from_string
  |> crypto.hash(crypto.Sha256, _)
  |> bit_array.base16_encode
  |> string.lowercase
}

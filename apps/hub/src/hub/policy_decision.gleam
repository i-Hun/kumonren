//// What the permission rules of one side decide about one call, for the preview.
//// It asks what a call asks: the rights of the person, the catalog with its
//// marks, the level of autonomy, the settings of the person and the named approvers.

import approval_rules.{type Rule}
import browser
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/autonomy.{type Autonomy}
import hub/autonomy_api
import hub/browser_approval
import hub/call_review
import hub/call_standing.{type Standing}
import hub/context.{type Context, Context}
import hub/named_approvers
import hub/person_calls.{type Governed}
import hub/team_approvers.{type Turn}
import mcp_hub
import mcp_preview
import person_autonomy.{type Aspect, Send}
import pog

pub const send = "send"

const company = "company"

/// A call to decide: who asks, in a conversation of which team, and the tool as
/// `server/tool`, `send` or one of the browser. `team` is `team/NAME`.
pub type Example {
  Example(person: String, team: Option(String), tool: String)
}

/// Whether a person can be there.
pub type Presence {
  Here
  /// They have to sign in first.
  Away
  /// Shut out, not let in yet, or nobody.
  Out
}

/// Why nothing could be decided.
pub type Unknown {
  Unread
  Broken(detail: String)
}

pub type Verdict {
  Allow
  Ask
  Deny
}

/// What decides.
pub type Reason {
  /// The tool is marked `allow`.
  ByMark
  /// The level of autonomy.
  ByLevel
  /// The person asks to be asked, in their settings or in the conversation.
  ByPerson
  /// The agent of a team asks before a critical action.
  ByTeam
  /// A rule names who may allow it.
  ByRule
  /// The person may not sign in.
  ShutOut
  NotInTeam
  NoServer
  NotForThem
  /// Also `send` without a receiver.
  NoTool
  /// The text of the server cannot be read.
  Unreadable
}

/// What the call itself or its turn decides too, which a preview does not have.
pub type Missing {
  /// The tool opens an address: without a yes only one that was written or shown.
  Address
  /// A turn may make only so many calls of the tool without a yes.
  CallCount
  /// The server wants the account of the person, and it is not connected.
  Connection
  /// The person has to sign in first, unless they allowed work without them.
  SignIn
  /// Nobody who would be asked may sign in: the question would get no answer.
  NoApprover
}

pub type Decision {
  Decision(
    verdict: Verdict,
    reason: Reason,
    approvers: List(String),
    missing: List(Missing),
  )
}

/// The rules of one side. `marked` is the catalog as its texts mark the tools.
pub type Policy {
  Policy(autonomy: Autonomy, rules: List(Rule), marked: Option(mcp_hub.Catalog))
}

/// Whose settings hold for a call, and the policy inside the limits of its team
/// and its card.
pub fn governed(policy: Policy, standing: Standing) -> #(Governed, Policy) {
  let within = person_autonomy.strictest(autonomy.ceiling(policy.autonomy), _)
  let governed = case standing.own {
    None -> person_calls.ByLevel(standing.asks_critical)
    Some(own) ->
      person_calls.of_settings(
        within(own.limit),
        own.settings,
        own.mode,
        program: own.program,
      )
  }
  let autonomy = autonomy.of_ceiling(within(standing.limit))
  #(governed, Policy(..policy, autonomy:))
}

/// `scopes` is what the person of the example may use now.
pub fn decide(
  context: Context,
  policy: Policy,
  governed: Governed,
  presence: fn(String) -> Presence,
  scopes: List(String),
  call: #(Example, Option(Turn)),
) -> Result(Decision, Unknown) {
  let present = fn() {
    present(context, policy, governed, presence, scopes, call)
  }
  case presence(call.0.person) {
    Out -> Ok(denied(ShutOut))
    Here -> present()
    Away -> {
      use found <- result.map(present())
      case found.verdict {
        Deny -> found
        Allow | Ask ->
          Decision(..found, missing: list.append(found.missing, [SignIn]))
      }
    }
  }
}

fn present(
  context: Context,
  policy: Policy,
  governed: Governed,
  presence: fn(String) -> Presence,
  scopes: List(String),
  call: #(Example, Option(Turn)),
) -> Result(Decision, Unknown) {
  let Example(person:, team:, tool:) = call.0
  // As `caller.of_grant`: an agent of a team has the servers of its team and of
  // the company.
  let right = case team {
    None -> Ok(scopes)
    Some(team) ->
      case list.contains(scopes, team) {
        True -> Ok(list.filter(scopes, list.contains([team, company], _)))
        False -> Error(Nil)
      }
  }
  let ruled = option.is_some(approval_rules.approvers(policy.rules, tool))
  let ask = question(context, policy, governed, tool, person, presence, _)
  case right, tool == send, is_browser(tool) {
    Error(Nil), _, _ -> Ok(denied(NotInTeam))
    Ok(_), True, _ ->
      Ok(case context.send {
        None -> denied(NoTool)
        Some(_) ->
          case
            autonomy.asks_send(policy.autonomy, ruled:)
            || person_calls.asks_send(governed)
          {
            True -> ask(Some(Send))
            False -> Decision(Allow, ByLevel, [], [])
          }
      })
    Ok(_), _, True -> {
      let changes = call_review.browser_change(tool)
      // As `browser_tool.run`: only a person in a conversation of their own.
      let there = case governed {
        person_calls.ByPerson(..) -> context.browser != None && team == None
        person_calls.ByLevel(..) | person_calls.ByProgram(..) -> False
      }
      use <- bool.guard(!there, Ok(denied(NoTool)))
      let waits =
        browser_approval.waits(policy.autonomy, governed, tool, ruled:)
      Ok(case waits, changes {
        True, _ -> ask(changes)
        False, None -> Decision(Allow, ByMark, [], [])
        False, Some(_) -> Decision(Allow, ByLevel, [], [])
      })
    }
    Ok(scopes), False, False ->
      of_catalog(context, policy, governed, scopes, presence, call)
  }
}

fn of_catalog(
  context: Context,
  policy: Policy,
  governed: Governed,
  scopes: List(String),
  presence: fn(String) -> Presence,
  call: #(Example, Option(Turn)),
) -> Result(Decision, Unknown) {
  let #(Example(person:, team:, tool:), turn) = call
  case context.mcp, policy.marked {
    Some(mcp), Some(marked) -> {
      let asked =
        autonomy.personal(
          marked,
          policy.autonomy,
          fn() { Ok(policy.rules) },
          fn(tool, mark) { person_calls.wants(governed, tool, mark) },
        )
      case mcp_hub.describe_tool(asked, scopes:, reference: tool) {
        Error(refusal) if refusal == mcp_hub.NoSuchTool ->
          absent(marked, scopes, tool)
        Error(refusal) ->
          case catalog_stop(refusal) {
            Broken(_) -> Ok(denied(Unreadable))
            Unread -> Error(Unread)
          }
        Ok(about) -> {
          use connected <- result.try(
            mcp_hub.connected(mcp.keys, about, person)
            |> result.replace_error(Unread),
          )
          let unconnected = case connected {
            True -> []
            False -> [Connection]
          }
          use mark <- result.try(
            mcp_hub.describe_tool(marked, scopes:, reference: tool)
            |> result.map_error(catalog_stop),
          )
          case mcp_hub.asks(about.mode) {
            True -> {
              let found =
                person_calls.aspect(mark.mode)
                |> question(
                  context,
                  policy,
                  governed,
                  tool,
                  person,
                  presence,
                  _,
                )
              use found <- result.map(team_question(
                context.database,
                team,
                turn,
                presence,
                found,
              ))
              let missing = list.append(unconnected, found.missing)
              Decision(..found, missing:)
            }
            False -> {
              let reason = case mark.mode == mcp_hub.allow {
                True -> ByMark
                False -> ByLevel
              }
              let missing =
                list.flatten([
                  unconnected,
                  option.map(about.opens, fn(_) { [Address] })
                    |> option.unwrap([]),
                  option.map(about.turn_limit, fn(_) { [CallCount] })
                    |> option.unwrap([]),
                ])
              Ok(Decision(Allow, reason, [], missing))
            }
          }
        }
      }
    }
    _, _ -> Ok(denied(NoServer))
  }
}

/// Who would be asked, as the question would be stored. A call asks them also
/// when none of them may sign in.
fn question(
  context: Context,
  policy: Policy,
  governed: Governed,
  tool: String,
  person: String,
  presence: fn(String) -> Presence,
  changes: Option(Aspect),
) -> Decision {
  let reason = case
    approval_rules.approvers(policy.rules, tool),
    autonomy.asks_aspect(policy.autonomy, changes)
  {
    Some(_), _ -> ByRule
    None, True -> ByLevel
    None, False ->
      case governed {
        person_calls.ByLevel(..) -> ByTeam
        person_calls.ByPerson(..) | person_calls.ByProgram(..) -> ByPerson
      }
  }
  let level = autonomy_api.level(Context(..context, autonomy: policy.autonomy))
  // Who asked to be asked gets no answer of the automatic approver.
  let human = call_review.human_policy(level, governed, tool, changes)
  // The rules of one tool always name somebody or nobody at all.
  let approvers =
    named_approvers.allowers(policy.rules, [tool], person)
    |> result.unwrap([person])
    |> list.filter(fn(id) { !human || id != approval_rules.automatic })
  let missing = case list.all(approvers, fn(id) { presence(id) == Out }) {
    True -> [NoApprover]
    False -> []
  }
  Decision(Ask, reason, approvers, missing)
}

fn team_question(
  database: pog.Connection,
  team: Option(String),
  turn: Option(Turn),
  presence: fn(String) -> Presence,
  decision: Decision,
) -> Result(Decision, Unknown) {
  case team, turn, decision.approvers {
    Some(team), Some(turn), [principal] if decision.reason == ByTeam -> {
      use candidates <- result.map(
        team_approvers.on_behalf_of(database, team, turn, principal)
        |> result.replace_error(Unread),
      )
      let active =
        list.filter(candidates.people, fn(id) { presence(id) == Here })
      let approvers = team_approvers.manual_targets(candidates, active)
      let approvers = case active {
        [] -> approvers
        _ -> list.sort(approvers, string.compare)
      }
      let missing = case list.all(approvers, fn(id) { presence(id) == Out }) {
        True -> [NoApprover]
        False -> []
      }
      Decision(..decision, approvers:, missing:)
    }
    _, _, _ -> Ok(decision)
  }
}

fn denied(reason: Reason) -> Decision {
  Decision(Deny, reason, [], [])
}

fn absent(
  store: mcp_hub.Catalog,
  scopes: List(String),
  tool: String,
) -> Result(Decision, Unknown) {
  mcp_preview.absence(store, scopes, server_of(tool))
  |> result.replace_error(Unread)
  |> result.map(fn(absence) {
    denied(case absence {
      mcp_preview.NoServer -> NoServer
      mcp_preview.NotForThem -> NotForThem
      mcp_preview.NoTool -> NoTool
    })
  })
}

pub fn is_browser(tool: String) -> Bool {
  list.contains(browser.tools, tool)
}

pub fn server_of(tool: String) -> String {
  case string.split_once(tool, "/") {
    Ok(#(server, _)) -> server
    Error(Nil) -> tool
  }
}

pub fn catalog_stop(refusal: mcp_hub.CatalogRefusal) -> Unknown {
  case refusal == mcp_hub.CatalogUnavailable {
    True -> Unread
    False -> Broken("mcp catalog: " <> string.inspect(refusal))
  }
}

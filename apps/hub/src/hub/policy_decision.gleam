//// What the permission rules of one side decide about one call, for the preview.
//// It asks what a call asks: the rights of the person, the catalog with its
//// marks, the level of autonomy, the settings of the person and the named approvers.

import api_keys
import approval_rules.{type Rule}
import autonomy_store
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
import hub/ceiling
import hub/context.{type Context, Context}
import hub/named_approvers
import hub/person_calls.{type Governed}
import mcp_hub
import mcp_preview
import person_autonomy.{type Aspect, Send}
import rights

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
/// and its card. `conversation` is the one that it was made in: it may have a
/// mode of its own, follow a card or be paid for by a key.
pub fn governed(
  context: Context,
  policy: Policy,
  example: Example,
  conversation: Option(String),
) -> Result(#(Governed, Policy), Unknown) {
  let at = Context(..context, autonomy: policy.autonomy)
  use limited <- result.try(
    case conversation, example.team {
      Some(id), _ -> ceiling.of_session(at, context.database, id)
      None, Some(team) -> ceiling.of_cards(at, context.database, team, [])
      None, None -> Ok(at)
    }
    |> result.replace_error(Unread),
  )
  use governed <- result.map(settings(context, policy, example, conversation))
  #(governed, Policy(..policy, autonomy: limited.autonomy))
}

fn settings(
  context: Context,
  policy: Policy,
  example: Example,
  conversation: Option(String),
) -> Result(Governed, Unknown) {
  let context = Context(..context, autonomy: policy.autonomy)
  let person = example.person
  let key = result.is_ok(api_keys.key_of_principal(person))
  case conversation, example.team, key {
    Some(id), _, _ ->
      person_calls.of(context, id) |> result.replace_error(Unread)
    None, Some(_), _ | None, None, True -> Ok(person_calls.ByLevel)
    None, None, False -> {
      use settings <- result.map(
        autonomy_store.settings(context.database, person:)
        |> result.replace_error(Unread),
      )
      autonomy_api.level(context)
      |> person_autonomy.resolve(settings, None)
      |> person_calls.ByPerson(None)
    }
  }
}

pub fn decide(
  context: Context,
  policy: Policy,
  governed: Governed,
  presence: fn(String) -> Presence,
  example: Example,
) -> Result(Decision, Unknown) {
  let person = example.person
  case presence(person) {
    Out -> Ok(denied(ShutOut))
    Here -> present(context, policy, governed, presence, example)
    Away -> {
      use found <- result.map(present(
        context,
        policy,
        governed,
        presence,
        example,
      ))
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
  example: Example,
) -> Result(Decision, Unknown) {
  let Example(person:, team:, tool:) = example
  use usable <- result.try(scopes(context, person))
  // As `caller.of_grant`: an agent of a team has the servers of its team and of
  // the company.
  let right = case team {
    None -> Ok(usable)
    Some(team) ->
      case list.contains(usable, team) {
        True -> Ok(list.filter(usable, list.contains([team, company], _)))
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
      let there = context.browser != None && team == None
      use <- bool.guard(
        !there || governed == person_calls.ByLevel,
        Ok(denied(NoTool)),
      )
      let waits =
        browser_approval.waits(policy.autonomy, governed, tool, ruled:)
      Ok(case waits, changes {
        True, _ -> ask(changes)
        False, None -> Decision(Allow, ByMark, [], [])
        False, Some(_) -> Decision(Allow, ByLevel, [], [])
      })
    }
    Ok(scopes), False, False ->
      of_catalog(context, policy, governed, scopes, presence, example)
  }
}

fn of_catalog(
  context: Context,
  policy: Policy,
  governed: Governed,
  scopes: List(String),
  presence: fn(String) -> Presence,
  example: Example,
) -> Result(Decision, Unknown) {
  let Example(person:, tool:, ..) = example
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
          use mark <- result.map(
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
              Decision(Allow, reason, [], missing)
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
    None, False -> ByPerson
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

pub fn scopes(
  context: Context,
  person: String,
) -> Result(List(String), Unknown) {
  rights.scopes(rights.postgres(context.database), person:, action: rights.Use)
  |> result.replace_error(Unread)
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

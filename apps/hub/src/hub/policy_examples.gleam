//// The calls that a preview of the permission rules decides: those
//// of the request, or who called which tool lately and, for a tool of the draft
//// that nobody called, one of the reader. No argument of a call is read.

import approval_rules.{type Rule}
import browser
import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/call_review
import hub/context.{type Context}
import hub/policy_decision.{type Example, type Unknown, Example, Unread}
import hub/team_approvers.{type Turn, Turn}
import mcp_hub
import mcp_preview
import people
import recent_calls
import rights_of_many

/// The most examples of one preview that a request names.
pub const limit = 200

/// Why there are no examples.
pub type Stop {
  NotExamples
  Undecided(Unknown)
}

/// What the preview could not decide at all.
pub type Gap {
  NoToolServers
  NoRecentCalls
  /// The draft names a tool that no server of the company has.
  UnknownTool(tool: String)
}

/// The tools of a server of the company, now and in the draft.
pub fn tools_of(
  servers: List(mcp_hub.ScopeServer),
  changes: List(mcp_preview.Change),
  name: String,
) -> List(String) {
  let now =
    list.filter_map(servers, fn(server) {
      case server.name == name {
        True -> option.to_result(server.text, Nil)
        False -> Error(Nil)
      }
    })
  let then =
    list.filter_map(changes, fn(change) {
      case change.name == name {
        True -> option.to_result(change.text, Nil)
        False -> Error(Nil)
      }
    })
  list.append(now, then)
  |> list.flat_map(mcp_preview.tools_of)
  |> list.unique
  |> list.map(fn(tool) { name <> "/" <> tool })
}

/// The tools that a rule of this name covers.
fn covered(tool: String, tools_of: fn(String) -> List(String)) -> List(String) {
  case string.split(tool, "/") {
    [server, "*"] -> tools_of(server)
    _ -> [tool]
  }
}

pub fn unknown(
  changes: List(Rule),
  tools_of: fn(String) -> List(String),
) -> List(Gap) {
  list.filter_map(changes, fn(change) {
    let tool = change.tool
    let found = case string.split(tool, "/") {
      [_, "*"] -> covered(tool, tools_of) != []
      [server, _] -> list.contains(tools_of(server), tool)
      _ -> True
    }
    case found {
      True -> Error(Nil)
      False -> Ok(UnknownTool(tool))
    }
  })
}

/// What the examples are chosen for.
pub type Draft {
  Draft(
    rules: List(Rule),
    servers: List(mcp_preview.Change),
    examples: List(Example),
    level_changes: Bool,
  )
}

/// `recent` are calls that were made, each with its turn; `named` are examples
/// of the request or of the reader for a tool nobody called.
pub type Found {
  Found(recent: List(#(Example, Turn)), named: List(Example), gaps: List(Gap))
}

/// Those of the request, or the last calls and, for a tool of the draft that
/// none of them called, one of the reader. An approved `send` and a call of the
/// browser leave none behind, so a new level asks about them too.
pub fn examples(
  context: Context,
  draft: Draft,
  viewer: String,
  tools_of: fn(String) -> List(String),
  askable: fn(Example) -> Bool,
) -> Result(Found, Stop) {
  case draft.examples {
    [] -> {
      use recent <- result.map(recent(context))
      // Only a call that the reader sees by name stands for its tool.
      let called =
        list.map(recent, fn(call) { call.0 })
        |> list.filter(fn(example) {
          example.person == viewer || askable(example)
        })
        |> list.map(fn(example) { example.tool })
      let send = case draft.level_changes, context.send {
        True, Some(_) -> [policy_decision.send]
        _, _ -> []
      }
      let browsing = case draft.level_changes, context.browser {
        True, Some(_) ->
          list.filter(browser.tools, fn(tool) {
            option.is_some(call_review.browser_change(tool))
          })
        _, _ -> []
      }
      let named =
        list.flatten([
          list.flat_map(draft.rules, fn(rule) { covered(rule.tool, tools_of) }),
          list.flat_map(draft.servers, fn(change) { tools_of(change.name) }),
          send,
          browsing,
        ])
        |> list.unique
        |> list.filter(fn(tool) { !list.contains(called, tool) })
        |> list.take(limit)
        |> list.map(Example(viewer, None, _))
      let gaps = case recent {
        [] -> [NoRecentCalls]
        _ -> []
      }
      Found(recent:, named:, gaps:)
    }
    given -> {
      use <- bool.guard(
        list.length(given) > limit
          || !list.all(given, fn(example) {
          askable(example)
          && approval_rules.is_tool(example.tool)
          && !string.ends_with(example.tool, "/*")
        }),
        Error(NotExamples),
      )
      Ok(Found(recent: [], named: given, gaps: []))
    }
  }
}

/// Who called what lately, each once. A conversation that nobody started here
/// is the local user's.
fn recent(context: Context) -> Result(List(#(Example, Turn)), Stop) {
  use found <- result.try(
    recent_calls.list(context.database)
    |> result.replace_error(Undecided(Unread)),
  )
  use owners <- result.map(
    rights_of_many.owners(
      context.database,
      sessions: list.map(found, fn(call) { call.session_id }) |> list.unique,
      otherwise: people.local_user.id,
    )
    |> result.replace_error(Undecided(Unread)),
  )
  list.filter_map(found, fn(call) {
    use #(person, team) <- result.map(dict.get(owners, call.session_id))
    #(Example(person, team, call.tool), Turn(call.session_id, call.turn_id))
  })
  |> list.unique
}

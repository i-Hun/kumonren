//// Rights that depend on who actually sent the opening and corrections.

import api_keys
import browser
import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/access
import hub/context.{type Context}
import hub/key_session
import hub/split_guard
import models
import rights.{type SessionRight}
import session_activity
import session_machines

pub const machine = "machine_command"

pub const search = "session_search"

/// Check again on every call. Automation can join a turn after the claim.
pub fn interactive(
  context: Context,
  session_id: String,
  turn_id: String,
  written: Bool,
) -> Result(Bool, access.Obstacle) {
  use <- bool.guard(written || context.reports != [], Ok(False))
  use payer <- result.try(
    api_keys.payer(context.database, session_id:)
    |> result.map_error(fn(trouble) {
      key_session.log(trouble)
      access.Unknown
    }),
  )
  use <- bool.guard(payer != None, Ok(False))
  use interactive <- result.try(
    session_activity.interactive(context.database, turn_id)
    |> result.replace_error(access.Unknown),
  )
  use <- bool.guard(!interactive, Ok(False))
  use part <- result.map(
    split_guard.part_of(context, session_id, turn_id)
    |> result.replace_error(access.Unknown),
  )
  part == None
}

pub fn offered(
  context: Context,
  right: SessionRight,
  session_id: String,
  turn_id: String,
  written: Bool,
) -> Result(List(String), access.Obstacle) {
  use allowed <- result.try(interactive(context, session_id, turn_id, written))
  use <- bool.guard(!allowed, Ok([]))
  use <- bool.guard(right.team != None, Ok([search]))
  use selected <- result.map(
    session_machines.selected(context.database, right.person, session_id)
    |> result.replace_error(access.Unknown),
  )
  let tools = case selected {
    True -> [search, machine]
    False -> [search]
  }
  list.append(tools, browsing(context))
}

/// A screenshot is only for a model that sees images.
fn browsing(context: Context) -> List(String) {
  let sees = models.image_tokens(context.route) > 0
  case context.browser {
    None -> []
    Some(_) ->
      list.filter(browser.tools, fn(tool) {
        sees || tool != browser.screenshot_tool
      })
  }
}

//// Which requests have backups.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/context.{type Context}
import hub/model_chain.{type Chain, Chain}
import hub/purpose
import hub/reply
import task_models
import wisp.{type Response}

/// An explicit choice of a person and a card's own model never get another
/// model. `own` says that the turn spends its own budget: an executor gets
/// backups only for a purpose that names executors, under the lead's limits.
pub fn of(
  context: Context,
  own: Bool,
  scope: String,
  kind: String,
  source: String,
) -> Result(Option(Chain), Response) {
  let configured = case kind, source {
    "card", "setting" -> True
    "card", _ -> False
    "specialist", "subagent" -> True
    _, "operator" -> True
    _, _ -> source == kind
  }
  let executors = case kind {
    "subagent" | "specialist" | "judge" | "compaction" -> True
    _ -> False
  }
  use <- bool.guard(!configured || { !own && !executors }, Ok(None))
  use chains <- result.map(
    task_models.backups(context.database, scope)
    |> result.map_error(fn(reason) { reply.refuse(purpose.refused(reason)) }),
  )
  let found = case list.key_find(chains, kind), kind, source {
    Error(Nil), "specialist", "subagent" -> list.key_find(chains, "subagent")
    found, _, _ -> found
  }
  found |> option.from_result |> option.map(Chain)
}

/// Looks up the chain of a request before it is sent.
pub fn chained(
  context: Context,
  own: Bool,
  purpose: Option(#(String, String, String)),
  next: fn(Option(Chain)) -> Response,
) -> Response {
  let found = case purpose {
    None -> Ok(None)
    Some(#(scope, kind, source)) -> of(context, own, scope, kind, source)
  }
  case found {
    Ok(chain) -> next(chain)
    Error(response) -> response
  }
}

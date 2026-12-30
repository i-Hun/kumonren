//// Same personal and team authority as the board model. A member may read
//// team choices; only a publisher sees team spending or writes defaults.

import gleam/bool
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/card_model
import hub/card_model_api
import hub/context.{type Context}
import hub/model_chain
import hub/purpose
import hub/reply
import hub/task_answer
import hub/team_board/shared
import hub/turn_access
import hub/wiki_api
import hub/wiki_reach
import hub/wiki_route
import model_routes
import people.{type Person}
import task_models
import tasks
import usage_requests
import wiki
import wisp.{type Request, type Response}

pub fn read(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use board, allowed <- card_model_api.scope(context, person, values)
  let db = context.database
  let stored = {
    use defaults <- result.try(task_models.purposes(db, board))
    use card <- result.try(task_models.setting(db, board))
    use chains <- result.map(task_models.backups(db, board))
    case card {
      None -> #(defaults, chains)
      Some(model) -> #([#("card", model), ..defaults], chains)
    }
  }
  case stored {
    Error(reason) -> task_answer.refused(reason)
    Ok(#(settings, chains)) -> {
      let operations = case allowed {
        False -> Ok([])
        True -> usage_requests.operations(db, board)
      }
      let skipped = {
        use rows <- result.try(result.replace_error(operations, Nil))
        let ids = list.map(rows, fn(row) { row.request_id })
        use skips <- result.map(
          model_routes.skips(db, ids) |> result.replace_error(Nil),
        )
        #(rows, skips)
      }
      use kinds <- served(offered(context, board))
      case skipped {
        Error(Nil) -> reply.problem("try_again", 503)
        Ok(#(rows, skips)) -> {
          let available = card_model.names(context)
          reply.ok(
            [
              #("can_edit", json.bool(allowed)),
              #("models", json.array(available, json.string)),
              #(
                "purposes",
                json.array(kinds, describe(
                  settings,
                  chains,
                  context.model,
                  available,
                  _,
                )),
              ),
              #("operations", json.array(rows, operation(_, skips))),
            ],
            200,
          )
        }
      }
    }
  }
}

/// Advice and wiki extraction are personal. The wiki choice also requires
/// the installation to have the wiki.
fn offered(
  context: Context,
  board: String,
) -> Result(List(String), wiki.Refusal) {
  case board {
    "person/" <> _ -> {
      use on <- result.map(
        wiki.enabled(context.database, [wiki_reach.installation]),
      )
      case on {
        [] -> list.filter(purpose.kinds, fn(kind) { kind != wiki_route.kind })
        _ -> purpose.kinds
      }
    }
    _ ->
      Ok(
        list.filter(purpose.kinds, fn(kind) {
          kind != wiki_route.kind && kind != purpose.advisor
        }),
      )
  }
}

fn describe(
  settings: List(#(String, String)),
  chains: List(#(String, List(String))),
  operator: String,
  available: List(String),
  kind: String,
) -> json.Json {
  let selected = list.key_find(settings, kind) |> option.from_result
  let choice = case kind {
    "chat" -> purpose.chat_default(settings, available)
    _ -> purpose.configured(settings, kind)
  }
  let #(effective, source) = case choice, kind {
    Some(choice), _ -> #(Some(choice.model), choice.source)
    None, "judge" | None, "scheduled" | None, "extraction" -> #(
      Some(operator),
      "operator",
    )
    None, "card" -> #(None, "chat")
    None, "subagent" | None, "specialist" -> #(None, "lead")
    None, "review" -> #(None, "card")
    None, "compaction" -> #(None, "session")
    None, _ -> #(None, "none")
  }
  json.object([
    #("purpose", json.string(kind)),
    #("model", json.nullable(selected, json.string)),
    #("effective_model", json.nullable(effective, json.string)),
    #("source", json.string(source)),
    #("chainable", json.bool(list.contains(model_chain.purposes, kind))),
    #(
      "backups",
      json.array(list.key_find(chains, kind) |> result.unwrap([]), json.string),
    ),
  ])
}

fn operation(
  row: usage_requests.Operation,
  skips: List(model_routes.Skip),
) -> json.Json {
  json.object([
    #("request_id", json.string(row.request_id)),
    #("purpose", json.string(row.purpose)),
    #("source", json.string(row.source)),
    #("model", json.string(row.model)),
    #("actual_model", json.nullable(row.actual_model, json.string)),
    #("cost_micro", json.nullable(row.cost_micro, json.int)),
    #("held_micro", json.int(row.held_micro)),
    #(
      "skipped",
      skips
        |> list.filter(fn(skip) { skip.request_id == row.request_id })
        |> json.array(skipped_route),
    ),
  ])
}

fn skipped_route(skip: model_routes.Skip) -> json.Json {
  let until = case skip.until {
    "" -> None
    until -> Some(until)
  }
  json.object([
    #("model", json.string(skip.route)),
    #("reason", json.string(skip.reason)),
    #("until", json.nullable(until, json.string)),
  ])
}

pub fn configure(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use board, allowed <- card_model_api.scope(context, person, values)
  use <- bool.lazy_guard(!allowed, fn() {
    card_model_api.denied(context, person, board, "model.purpose")
  })
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  let decoder = {
    use kind <- decode.field("purpose", decode.string)
    use model <- decode.field("model", decode.optional(decode.string))
    use backups <- decode.optional_field(
      "backups",
      None,
      decode.optional(decode.list(decode.string)),
    )
    decode.success(#(kind, model, backups))
  }
  case decode.run(body, decoder) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(#(kind, model, backups)) -> {
      use kinds <- served(offered(context, board))
      // The card's own model is set with the board; only its backups are here.
      let card = kind == "card" && model == None && backups != None
      let names = option.unwrap(backups, [])
      let known = !card && kind != "card" && list.contains(kinds, kind) || card
      let chainable = names == [] || list.contains(model_chain.purposes, kind)
      use <- bool.lazy_guard(!known || !chainable, fn() {
        reply.problem("invalid_purpose", 422)
      })
      let offered = card_model.names(context)
      use <- bool.lazy_guard(
        list.unique(names) != names
          || list.any(names, fn(name) { !list.contains(offered, name) }),
        fn() { reply.problem("invalid_backups", 422) },
      )
      let key = shared.digest([board, person.id, key])
      use tx <- card_model_api.change(
        context,
        person,
        "model.purpose",
        board,
        model,
      )
      use first <- result.try(case card {
        True -> Ok(tasks.Repeated)
        False -> task_models.configure_purpose(tx, board, kind, model, key)
      })
      case backups {
        None -> Ok(first)
        Some(names) -> {
          use second <- result.map(task_models.configure_backups(
            tx,
            board,
            kind,
            names,
            key,
          ))
          let repeated = first == tasks.Repeated && second == tasks.Repeated
          case repeated {
            True -> tasks.Repeated
            False -> tasks.Applied
          }
        }
      }
    }
  }
}

fn served(
  found: Result(List(String), wiki.Refusal),
  next: fn(List(String)) -> Response,
) -> Response {
  case found {
    Ok(kinds) -> next(kinds)
    Error(refusal) -> wiki_api.refused(refusal)
  }
}

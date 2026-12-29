//// Which models of a chain wait for a reset. A gateway may limit each model,
//// or the credential that several models share. Nobody says which:
//// after two models of one credential were refused, it counts as spent, and
//// until it answers again only one of the refused models asks at a time, and
//// holds the others for a minute at most.

import gleam/bool
import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import model_routes
import pog
import storage

/// One model may have spent its day while the others have not: its refusal
/// holds a spent credential no longer than this.
const longest_hold_ms = 60_000

pub fn of_route(name: String) -> String {
  "route:" <> name
}

fn of_credential(quota: String) -> String {
  "quota:" <> quota
}

/// A model that has not been refused itself does not wait for its credential.
pub fn cooling(
  db: pog.Connection,
  name: String,
  quota: String,
) -> Result(Option(model_routes.Reset), storage.Failure) {
  use refused <- result.try(model_routes.cooled(db, [of_route(name)]))
  case refused {
    True -> model_routes.cooling(db, [of_route(name), of_credential(quota)])
    False -> Ok(None)
  }
}

/// Whether the model or its credential has cooled since it last answered.
pub fn cooled(
  db: pog.Connection,
  name: String,
  quota: String,
) -> Result(Bool, storage.Failure) {
  model_routes.cooled(db, [of_route(name), of_credential(quota)])
}

pub fn warmed(
  db: pog.Connection,
  name: String,
  quota: String,
) -> Result(Nil, storage.Failure) {
  model_routes.warmed(db, [of_route(name), of_credential(quota)])
}

/// `waited` is the wait of another model of the credential in this request.
pub fn refused(
  db: pog.Connection,
  name: String,
  quota: String,
  why: model_routes.Refused,
  waited: Option(Int),
) -> Result(Nil, storage.Failure) {
  use _ <- result.try(model_routes.cool(db, of_route(name), why.cooldown_ms))
  case why {
    model_routes.RouteRefused(_) -> Ok(Nil)
    model_routes.QuotaRefused(ms) -> {
      let credential = of_credential(quota)
      use spent <- result.try(case waited {
        Some(_) -> Ok(True)
        None -> model_routes.cooled(db, [credential])
      })
      use <- bool.guard(!spent, Ok(Nil))
      let shortest = int.min(ms, option.unwrap(waited, ms))
      model_routes.cool(db, credential, int.min(shortest, longest_hold_ms))
    }
  }
}

/// The refused models of a spent credential go round: the one with the earliest
/// reset takes the first of their places. `of` gives the name and the credential.
pub fn ordered(
  db: pog.Connection,
  routes: List(route),
  of: fn(route) -> Option(#(String, String)),
) -> Result(List(route), storage.Failure) {
  let known =
    list.filter_map(routes, fn(route) {
      option.to_result(of(route), Nil)
      |> result.map(fn(is) { #(of_route(is.0), #(of_credential(is.1), route)) })
    })
  let credentials = list.map(known, fn(entry) { entry.1.0 }) |> list.unique
  let names = list.map(known, fn(entry) { entry.0 })
  // Most chains have one model of each credential.
  use <- bool.guard(list.length(credentials) == list.length(names), Ok(routes))
  use soonest <- result.map(model_routes.soonest(
    db,
    list.append(credentials, names),
  ))
  let spent = list.filter(credentials, list.contains(soonest, _))
  let turns =
    list.filter_map(soonest, list.key_find(known, _))
    |> list.group(fn(entry) { entry.0 })
    |> dict.filter(fn(credential, _) { list.contains(spent, credential) })
    |> dict.map_values(fn(_, entries) {
      list.reverse(entries) |> list.map(fn(entry) { entry.1 })
    })
  let #(_, placed) =
    list.map_fold(routes, turns, fn(turns, route) {
      let credential = case of(route) {
        Some(#(name, quota)) ->
          case list.contains(soonest, of_route(name)) {
            True -> of_credential(quota)
            False -> ""
          }
        None -> ""
      }
      case dict.get(turns, credential) {
        Ok([first, ..rest]) -> #(dict.insert(turns, credential, rest), first)
        Ok([]) | Error(Nil) -> #(turns, route)
      }
    })
  placed
}

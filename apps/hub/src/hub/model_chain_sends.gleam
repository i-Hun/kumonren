//// What a chain has already sent for one request. A model keeps the
//// send ids it has used, and a send without a known outcome is remembered.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/pair
import gleam/result
import gleam/string
import hub/context.{type Context}
import model_routes
import models
import storage
import usage
import wisp

pub type Plan {
  Plan(
    /// Each model with the slot of its send ids, in the order to ask.
    places: List(#(String, Int)),
    /// The position of the route that may have answered already.
    owner: Option(Int),
    /// How many routes may be asked from there. An unknown outcome keeps the
    /// request with its model, so then only that one.
    most: Int,
  )
}

type Send {
  Send(slot: Int, sent: usage.Sent)
}

/// `names` is the chain as the owner has it now. A model the owner removed
/// stays at the end if it may have answered.
pub fn plan(
  context: Context,
  id: String,
  names: List(String),
) -> Result(Plan, storage.Failure) {
  use sends <- result.try(sends(context, id))
  use live <- result.try(live(context, sends))
  use unknown <- result.try(unknown(context, live))
  let removed =
    list.map(live, fn(send) { send.sent.route })
    |> list.filter(fn(name) { !list.contains(names, name) })
    |> list.unique
  let places = placed(list.append(names, removed), sends)
  let positions = list.index_map(places, fn(place, at) { #(at, place) })
  use owner <- result.map(
    list.try_fold(positions, None, fn(owner, entry) {
      let #(position, #(_, slot)) = entry
      use claimed <- result.map(
        model_routes.claimed(
          context.database,
          model_routes.route_id(id, slot),
          usage.has_reservation(context.database, _),
        ),
      )
      case claimed {
        True -> Some(position)
        False -> owner
      }
    }),
  )
  let stuck =
    list.find(positions, fn(entry) { list.contains(unknown, entry.1.0) })
  case stuck {
    Ok(#(position, _)) -> Plan(places:, owner: Some(position), most: 1)
    Error(Nil) -> Plan(places:, owner:, most: list.length(places))
  }
}

/// The chain of the owner, or `empty` for a request without one that a chain
/// has sent or passed over before.
pub fn kept(
  context: Context,
  id: String,
  chain: Option(chain),
  empty: chain,
) -> Result(Option(chain), storage.Failure) {
  use <- bool.guard(option.is_some(chain), Ok(chain))
  use found <- result.map(chained(context, id))
  case found {
    True -> Some(empty)
    False -> None
  }
}

/// Only a chain records a refused send or a skipped route.
fn chained(context: Context, id: String) -> Result(Bool, storage.Failure) {
  model_routes.touched(context.database, id, list.map(slotted(id), pair.first))
}

/// Whether any send of this request may have been answered.
pub fn has_unknown(
  context: Context,
  id: String,
) -> Result(Bool, storage.Failure) {
  use sends <- result.try(sends(context, id))
  use live <- result.try(live(context, sends))
  use found <- result.map(unknown(context, live))
  found != []
}

fn sends(context: Context, id: String) -> Result(List(Send), storage.Failure) {
  let slotted = slotted(id)
  use found <- result.map(usage.series_reservations(
    context.database,
    list.map(slotted, pair.first),
  ))
  list.filter_map(found, fn(sent) {
    list.key_find(slotted, sent.request_id)
    |> result.map(Send(_, sent))
  })
}

/// Every send id of every slot, with its slot.
fn slotted(id: String) -> List(#(String, Int)) {
  list.flat_map(model_routes.slots, fn(slot) {
    list.map(model_routes.send_ids(id, slot), fn(send) { #(send, slot) })
  })
}

/// The sends that reached a provider and were not refused.
fn live(
  context: Context,
  sends: List(Send),
) -> Result(List(Send), storage.Failure) {
  use marked <- result.map(
    list.try_map(sends, fn(send) {
      case send.sent.state {
        "sent" | "settled" ->
          model_routes.is_refused(context.database, send.sent.request_id)
          |> result.map(fn(refused) { #(send, !refused) })
        _ -> Ok(#(send, False))
      }
    }),
  )
  list.filter(marked, pair.second) |> list.map(pair.first)
}

fn unknown(
  context: Context,
  live: List(Send),
) -> Result(List(String), storage.Failure) {
  use found <- result.map(
    list.try_map(live, fn(send) {
      model_routes.is_answered(context.answers, send.sent.request_id)
      |> result.map(fn(answered) { #(send.sent.route, !answered) })
    }),
  )
  list.filter(found, pair.second) |> list.map(pair.first)
}

/// A model keeps the slot it has used; the others take free slots in order.
fn placed(names: List(String), sends: List(Send)) -> List(#(String, Int)) {
  let used = list.map(sends, fn(send) { send.slot })
  let free =
    list.filter(model_routes.slots, fn(slot) { !list.contains(used, slot) })
  let #(_, placed) =
    list.map_fold(names, free, fn(free, name) {
      case list.find(sends, fn(send) { send.sent.route == name }), free {
        Ok(send), _ -> #(free, Ok(#(name, send.slot)))
        Error(Nil), [slot, ..rest] -> #(rest, Ok(#(name, slot)))
        Error(Nil), [] -> #([], Error(Nil))
      }
    })
  result.values(placed)
}

/// What follows a paid answer once its marks were `cleared`. After a lost
/// database the request comes again and replays the saved answer; a defect
/// would only lose it.
pub fn answered(
  done: models.Completion,
  cleared: Result(Nil, storage.Failure),
) -> Result(models.Completion, storage.Failure) {
  case cleared {
    Ok(Nil) -> Ok(done)
    Error(storage.Unavailable) if done.save_failure == None ->
      Error(storage.Unavailable)
    Error(storage.Unavailable as failure)
    | Error(storage.Constraint(_) as failure)
    | Error(storage.Defect(_) as failure) -> {
      wisp.log_error("model marks not cleared: " <> string.inspect(failure))
      Ok(done)
    }
  }
}

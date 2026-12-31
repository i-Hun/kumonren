//// Calls of MCP tools under a limit below the level of the installation. A limit
//// of the whole board of the person stands for the one of a team or a card.

import audit
import autonomy_ceiling
import exception
import gleam/dict
import gleam/erlang/process
import gleam/option.{None}
import gleam/string
import hub/action_log_support as log
import hub/autonomy.{Full}
import hub/mcp/tools_support.{type Hub, Works}
import hub/send_record
import hub/send_support
import hub/support.{type Turn}
import hub/team_board_support as board
import person_autonomy.{type Level, ReadOnly, ReversibleOnly, Unlimited}
import pog
import storage

fn limit(database: pog.Connection, level: Level) -> Nil {
  let assert Ok(_) = {
    use tx <- storage.transaction(database, fn(failure) { failure })
    autonomy_ceiling.set(tx, board: "person/local", task: None, level:)
  }
  Nil
}

fn with_hub(meanwhile: fn(Hub) -> Nil, run: fn(Hub) -> Nil) -> Nil {
  use hub <- tools_support.hub_at(Full, Works, meanwhile)
  use <- exception.defer(fn() { limit(hub.database, Unlimited) })
  run(hub)
}

fn drop(hub: Hub, turn: Turn, id: String) -> #(Int, String) {
  tools_support.call(hub, turn, id, "drop", "{\"id\":7}")
}

pub fn a_limit_asks_about_a_call_that_the_installation_lets_through_test() -> Nil {
  use hub <- with_hub(fn(_) { Nil })
  let before = log.mark(hub.database)
  let #(session, turn) = send_support.claimed(hub.context)
  tools_support.unattended(hub.database, session)
  limit(hub.database, ReversibleOnly)
  // It can be taken back.
  assert send_support.content(drop(hub, turn, "c1")) == "worked"
  let assert [entry] =
    log.named(log.after(hub.database, before), "mcp.started")
    |> log.targeting(send_record.request_id(turn.id, "c1"))
  assert dict.get(entry.action.facts, "autonomy")
    == Ok(audit.Code("reversible"))
  limit(hub.database, ReadOnly)
  assert drop(hub, turn, "c2") == send_support.waiting
  assert tools_support.sends(hub) == 1
}

/// The hub had let the call go. The gateway asks after the limit was set.
pub fn a_limit_stops_a_call_that_is_on_its_way_test() -> Nil {
  use hub <- with_hub(fn(hub) { limit(hub.database, ReadOnly) })
  let #(session, turn) = send_support.claimed(hub.context)
  tools_support.unattended(hub.database, session)
  assert string.contains(
    send_support.content(drop(hub, turn, "c1")),
    "not sent: the hub refused it",
  )
  assert tools_support.sends(hub) == 0
}

/// The change began before the gateway asked and is not visible yet.
pub fn a_call_waits_for_a_change_of_the_limit_in_flight_test() -> Nil {
  // Another hub, with connections of its own.
  use other <- support.with_database
  let begun = process.new_subject()
  let change = fn(_: Hub) {
    process.spawn(fn() {
      let assert Ok(_) = {
        use tx <- storage.transaction(other, fn(failure) { failure })
        let assert Ok(_) =
          autonomy_ceiling.set(
            tx,
            board: "person/local",
            task: None,
            level: ReadOnly,
          )
        process.send(begun, Nil)
        process.sleep(700)
        Ok(Nil)
      }
    })
    let assert Ok(Nil) = process.receive(begun, 5000)
    Nil
  }
  use hub <- with_hub(change)
  let #(session, turn) = send_support.claimed(hub.context)
  tools_support.unattended(hub.database, session)
  assert string.contains(
    send_support.content(drop(hub, turn, "c1")),
    "not sent",
  )
  assert tools_support.sends(hub) == 0
}

/// No settings of a person hold for a team, so only the level can ask.
pub fn a_limit_of_a_team_stops_a_call_that_is_on_its_way_test() -> Nil {
  use world <- board.with_world
  let team = "team/" <> world.team
  let change = fn(hub: Hub) {
    let assert Ok(_) = {
      use tx <- storage.transaction(hub.database, fn(failure) { failure })
      autonomy_ceiling.set(tx, board: team, task: None, level: ReadOnly)
    }
    Nil
  }
  use hub <- tools_support.hub_at(Full, Works, change)
  let context = support.with_sandboxes(hub.context)
  let world = board.World(..world, context:)
  let hub = tools_support.Hub(..hub, context:)
  let title = support.fresh("Calls")
  let id = board.added(world, title, "agent")
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  let #(turn, _) = board.engine_takes(world, title)
  assert string.contains(
    send_support.content(drop(hub, turn, "c1")),
    "not sent: the hub refused it",
  )
  assert tools_support.sends(hub) == 0
  assert drop(hub, turn, "c2") == send_support.waiting
}

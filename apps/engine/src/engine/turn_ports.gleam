//// Connect the model loop to the turn's journal and tool execution.

import agent_loop
import engine/assignment.{type Assignment}
import engine/hub_client.{type Send, type Turn}
import engine/journal
import engine/model
import gleam/erlang/process
import gleam/result

/// How often a running batch of calls is looked at.
const poll_ms = 1000

pub fn connect(
  send: Send,
  turn: Turn,
  assignment: Assignment,
  model_pause_ms: Int,
  draining: fn() -> Bool,
  steer_policy: agent_loop.SteerPolicy,
) -> agent_loop.TurnPorts {
  let pending = process.new_subject()
  let execute =
    agent_loop.execute_in_processes(assignment.execute, fn() { False }, poll_ms)
  let reported = fn(reports) {
    process.send(pending, journal.Reports(reports))
    reports
  }
  agent_loop.turn_ports(
    complete: fn(request) {
      let answer = model.complete(send, turn, request, model_pause_ms, draining)
      use reply <- result.map(answer)
      let replay =
        journal.Completion(
          request.number,
          request.max_output_tokens,
          reply.finish,
        )
      process.send(pending, replay)
      reply
    },
    record: fn(position, entries, corrections) {
      let replay = case process.receive(pending, within: 0) {
        Ok(replay) -> replay
        Error(Nil) -> journal.Record
      }
      journal.record(send, turn, position, entries, replay, corrections)
    },
    execute: fn(calls) { reported(execute(calls)) },
    // A stop needs no port: the hub refuses the next request of the loop,
    // and a renewal interrupts the loop with its running calls.
    control: fn() {
      case draining() {
        True -> agent_loop.pause_turn()
        False -> agent_loop.continue_turn()
      }
    },
    steering: fn() { journal.steering(send, turn) },
    steer_policy:,
  )
  |> assignment.with_recovery(assignment, reported)
}

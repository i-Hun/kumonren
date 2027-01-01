//// Checks the answered ticks of conversation loops, each in a process of its
//// own: a model that gives no answer holds its own loop and no other.

import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/otp/actor
import gleam/otp/supervision
import hub/context.{type Context}
import hub/conversation_repeat
import hub/guard
import hub/web_providers
import trigger_loops.{type Tick}

const every_ms = 2000

/// A few, so that they leave the database and the provider to the turns.
const at_once = 10

type Event {
  Poll
  Answered(List(Tick))
  Checked(trigger_id: String)
}

pub fn supervised(context: Context) -> supervision.ChildSpecification(Nil) {
  supervision.worker(fn() { start(context, period_ms: every_ms, at_once:) })
}

pub fn start(
  context: Context,
  period_ms period_ms: Int,
  at_once at_once: Int,
) -> actor.StartResult(Nil) {
  actor.new_with_initialiser(1000, fn(events: Subject(Event)) {
    process.send_after(events, period_ms, Poll)
    actor.initialised(#(events, [])) |> Ok
  })
  |> actor.on_message(fn(state, event) {
    let #(events, checking) = state
    case event {
      Poll -> {
        guard.run("loop outcomes not read", fn() {
          process.send(events, Answered(conversation_repeat.answered(context)))
        })
        process.send_after(events, period_ms, Poll)
        actor.continue(state)
      }
      Answered(ticks) -> {
        let started =
          list.filter(ticks, fn(tick) {
            !list.contains(checking, tick.trigger_id)
          })
          // A check that another hub began ends at once and comes again. In a
          // fixed order such loops would keep the others out.
          |> list.shuffle
          |> list.take(at_once - list.length(checking))
          |> list.map(check(context, events, _))
        actor.continue(#(events, list.append(started, checking)))
      }
      Checked(trigger_id) ->
        actor.continue(#(
          events,
          list.filter(checking, fn(one) { one != trigger_id }),
        ))
    }
  })
  |> actor.start
}

/// Starts the check and returns the loop that it holds.
fn check(context: Context, events: Subject(Event), tick: Tick) -> String {
  process.spawn_unlinked(fn() {
    web_providers.pass(context, "loop outcome not checked", fn(context) {
      conversation_repeat.check(context, tick, context.clock.now())
    })
    process.send(events, Checked(tick.trigger_id))
  })
  tick.trigger_id
}

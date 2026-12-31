//// Whether a command on the person's own computer waits for them at its
//// terminal. Looked up when the machine takes the command, so that the choice of
//// the person at that moment holds.

import gleam/bool
import gleam/result
import hub/context.{type Context}
import hub/outside
import hub/person_calls.{Unread}
import hub/personal_tools
import hub/unasked
import person_autonomy.{Machine}
import session_machines.{type Delivery}
import storage
import wisp

/// What cannot be read or recorded asks. The exact command stays in the row of
/// its delivery and in the journal of the turn.
pub fn asks(context: Context, delivery: Delivery) -> Bool {
  case without(context, delivery) {
    Ok(free) -> !free
    Error(Unread) -> {
      wisp.log_warning("machine command asks: settings not read or recorded")
      True
    }
  }
}

/// Whether it may run without the person, with that written down.
fn without(
  context: Context,
  delivery: Delivery,
) -> Result(Bool, person_calls.Unread) {
  use governed <- result.try(person_calls.of(context, delivery.session_id))
  use <- bool.guard(!person_calls.leaves(governed, Machine), Ok(False))
  use outside <- result.try(
    outside.reached(context, delivery.session_id)
    |> result.replace_error(Unread),
  )
  use transaction <- storage.transaction(context.database, fn(_) { Unread })
  unasked.record(
    context,
    transaction,
    governed,
    Machine,
    turn_id: delivery.turn_id,
    call_id: delivery.call_id,
    tool: personal_tools.machine,
    person: delivery.owner,
    outside:,
  )
  |> result.replace(True)
  |> result.replace_error(Unread)
}

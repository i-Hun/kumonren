//// Consume an approval and record what it permits in the same transaction.

import approvals/ports
import approvals/send/postgres as send
import approvals/use_once/handler.{type Command}
import gleam/result
import pog.{type Connection}

pub fn for_send(
  transaction: Connection,
  command: Command,
  call_id: String,
) -> Result(Nil, ports.StoreError) {
  use _ <- result.try(handler.within(transaction, command))
  send.insert(transaction, command.request_id, call_id, command.turn_id)
}

pub fn for_list(
  transaction: Connection,
  command: Command,
  calls: List(#(String, String, String)),
) -> Result(Nil, ports.StoreError) {
  use _ <- result.try(handler.within(transaction, command))
  send.allow_calls(transaction, command.request_id, command.turn_id, calls)
}

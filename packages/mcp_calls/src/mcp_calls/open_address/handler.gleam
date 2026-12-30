//// Slice: whether a tool may open an address without asking a person. It may when
//// a person wrote the address in the conversation, or when a tool of the same
//// server showed it there. Any other one was made up by the model, and with it a
//// page could make the model carry what it knows to the owner of a host.

import gleam/result
import mcp_calls/open_address/postgres
import mcp_calls/open_address/rule
import mcp_calls/store_error.{type StoreError}
import pog.{type Connection} as _

pub type Command {
  Command(
    session_id: String,
    server: String,
    address: String,
    /// What people wrote in the conversation.
    written: List(String),
  )
}

pub fn handle(
  database: Connection,
  command: Command,
) -> Result(Bool, StoreError) {
  let Command(session_id:, server:, address:, written:) = command
  case rule.check(address, written) {
    rule.Invalid -> Ok(False)
    rule.Named -> Ok(True)
    rule.CheckAnswers(page) -> {
      use answers <- result.map(postgres.answers(database, session_id, server))
      rule.answers_show(page, answers)
    }
  }
}

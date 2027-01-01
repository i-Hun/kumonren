//// A preview reads each person and each limit once, however many calls it shows.

import exception
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/autonomy
import hub/company_people
import hub/context.{Context}
import hub/policy_preview.{Draft}
import hub/statement_counter
import hub/support
import pog

/// Calls of one member of many teams, each in a conversation of its own.
fn calls(database: pog.Connection, person: String, count: Int) -> Nil {
  use statement <- list.each([
    "insert into rights.scope (scope, created_by)
     select 'team/' || $1 || '-' || n, 'local' from generate_series(1, 300 + 0 * $2::int) n
     on conflict do nothing",
    "insert into rights.role_change (scope, person, change, role, changed_by)
     select 'team/' || $1 || '-' || n, $1, 1, 'member', 'local'
     from generate_series(1, 300 + 0 * $2::int) n on conflict do nothing",
    "insert into rights.session (session_id, person, name)
     select $1 || '-' || n, $1, n::text from generate_series(1, $2::int) n
     on conflict do nothing",
    "insert into mcp_calls.call (turn_id, call_id, digest, session_id, tool, created_at)
     select $1 || '-' || n, 'c', 'd', $1 || '-' || n, 'send', now() + interval '1 day'
     from generate_series(1, $2::int) n on conflict do nothing",
  ])
  let assert Ok(_) =
    pog.query(statement)
    |> pog.parameter(pog.text(string.lowercase(person)))
    |> pog.parameter(pog.int(count))
    |> pog.execute(database)
  Nil
}

fn forget_calls(database: pog.Connection) -> Nil {
  let assert Ok(_) =
    pog.query("delete from mcp_calls.call") |> pog.execute(database)
  Nil
}

pub fn more_calls_cost_no_more_statements_test() -> Nil {
  use database, heard <- statement_counter.with_database
  let context = Context(..support.hub(database, None), autonomy: autonomy.Full)
  let person = company_people.someone(database, "Ann").id
  let draft = Draft(Some(autonomy.Read), [], [], [])
  let cost = fn() {
    let #(answer, statements) =
      statement_counter.capture(heard, fn() {
        policy_preview.run(context, draft, "local")
      })
    let assert Ok(_) = answer
    list.length(statements)
  }
  // All tests look at the last calls, whoever made them.
  forget_calls(database)
  use <- exception.defer(fn() { forget_calls(database) })
  calls(database, person, 2)
  let few = cost()
  calls(database, person, 200)
  assert cost() == few
  assert few == 13
}

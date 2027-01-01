//// The pool forgets a connection that the server closed while a caller held
//// it. It ends only the backend of its own pool.

import gleam/dynamic/decode
import gleam/erlang/process
import gleam/list
import hub/support
import pog

pub fn connection_closed_while_held_is_not_used_again_test() -> Nil {
  // One connection, so a dead one cannot hide behind healthy ones.
  use database <- support.with_database
  use other <- support.with_database

  let held =
    pog.transaction(database, fn(connection) {
      let assert Ok(pog.Returned(rows: [backend], ..)) =
        pog.query("select pg_backend_pid()")
        |> pog.returning(decode.at([0], decode.int))
        |> pog.execute(connection)
      // Ended from outside, between two queries of the holder: the connection
      // is told by its socket, not by a query of the caller.
      let assert Ok(_) =
        // Returns once the backend is gone, however busy the server is.
        pog.query("select pg_terminate_backend($1, 10000)")
        |> pog.parameter(pog.int(backend))
        |> pog.execute(other)
      // The pool connects again while the caller still holds the old one. The
      // old connection process first reports its end, slow in a new node.
      process.sleep(3000)
      Error(Nil)
    })
  let assert Error(_) = held

  list.repeat(Nil, 4)
  |> list.each(fn(_) {
    let assert Ok(_) = pog.query("select 1") |> pog.execute(database)
  })
}

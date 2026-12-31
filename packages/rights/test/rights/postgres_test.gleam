import pog
import rights/ports
import rights/postgres

pub fn a_timed_out_query_is_retryable_test() -> Nil {
  let outcome: Result(Nil, pog.QueryError) = Error(pog.QueryTimeout)
  assert postgres.query(outcome) == Error(ports.StoreUnavailable)
}

pub fn an_unexpected_query_shape_is_a_defect_test() -> Nil {
  let outcome: Result(Nil, pog.QueryError) =
    Error(pog.UnexpectedArgumentCount(expected: 2, got: 1))
  assert postgres.query(outcome)
    == Error(ports.StoreDefect(detail: "argument count"))
}

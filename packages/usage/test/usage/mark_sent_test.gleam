import usage
import usage/database

pub fn an_invalid_id_is_refused_even_when_the_pool_is_offline_test() -> Nil {
  assert usage.mark_sent(database.offline_store(), request_id: "")
    == Error(usage.Invalid(field: "request_id"))
}

import usage
import usage/database

pub fn an_invalid_id_is_refused_even_when_the_pool_is_offline_test() -> Nil {
  assert usage.release(database.offline_store(), request_id: "a b")
    == Error(usage.Invalid(field: "request_id"))
}

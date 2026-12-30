import gleam/dict
import installation/domain.{Row}
import installation/load/handler
import installation/ports.{type Seals, Seals}

fn seals() -> Seals {
  Seals(seal: fn(_, value) { Ok(value) }, open: fn(_, value) {
    case value {
      "sealed" -> Ok("sk-1")
      _ -> Error(ports.Unsealable)
    }
  })
}

pub fn sealed_values_are_opened_test() -> Nil {
  let rows = [
    Row("KUMONREN_MODEL", "m", False),
    Row("KUMONREN_MODEL_KEY", "sealed", True),
  ]
  let assert Ok(values) = handler.opened_values(seals(), rows)
  assert values
    == dict.from_list([
      #("KUMONREN_MODEL", "m"),
      #("KUMONREN_MODEL_KEY", "sk-1"),
    ])
}

pub fn a_value_of_another_secret_fails_the_whole_load_test() -> Nil {
  let rows = [Row("KUMONREN_MODEL_KEY", "other", True)]
  assert handler.opened_values(seals(), rows) == Error(handler.NotOpened)
}

pub fn a_stored_name_outside_the_list_is_ignored_test() -> Nil {
  let rows = [Row("DATABASE_URL", "x", False)]
  assert handler.opened_values(seals(), rows) == Ok(dict.new())
}

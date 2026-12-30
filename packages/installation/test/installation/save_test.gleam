import installation/domain.{Row}
import installation/ports.{type Seals, Seals}
import installation/save/handler

fn seals() -> Seals {
  Seals(seal: fn(name, value) { Ok(name <> ":" <> value) }, open: fn(_, value) {
    Ok(value)
  })
}

pub fn secrets_are_sealed_and_others_are_not_test() -> Nil {
  assert handler.prepare(seals(), ["KUMONREN_MODEL"], [
      #("KUMONREN_MODEL", "m"),
      #("KUMONREN_MODEL_KEY", "sk-1"),
      #("KUMONREN_TELEGRAM_TOKEN", ""),
    ])
    == Ok([
      Row("KUMONREN_MODEL", "m", False),
      Row("KUMONREN_MODEL_KEY", "KUMONREN_MODEL_KEY:sk-1", True),
      Row("KUMONREN_TELEGRAM_TOKEN", "", False),
    ])
}

pub fn a_name_outside_the_list_is_refused_test() -> Nil {
  assert handler.prepare(seals(), [], [#("DATABASE_URL", "x")])
    == Error(handler.NotAllowed("DATABASE_URL"))
  assert handler.prepare(seals(), ["KUMONREN_TOKEN"], [])
    == Error(handler.NotAllowed("KUMONREN_TOKEN"))
}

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

pub fn langfuse_project_keys_are_both_sealed_under_their_respective_names_test() -> Nil {
  let url = "KUMONREN_LANGFUSE_URL"
  let public = "KUMONREN_LANGFUSE_PUBLIC_KEY"
  let secret = "KUMONREN_LANGFUSE_SECRET_KEY"
  assert handler.prepare(seals(), [url, public, secret], [
      #(url, "https://langfuse.internal"),
      #(public, "public-synthetic"),
      #(secret, "secret-synthetic"),
    ])
    == Ok([
      Row(url, "https://langfuse.internal", False),
      Row(public, public <> ":public-synthetic", True),
      Row(secret, secret <> ":secret-synthetic", True),
    ])
}

pub fn a_name_outside_the_list_is_refused_test() -> Nil {
  assert handler.prepare(seals(), [], [#("DATABASE_URL", "x")])
    == Error(handler.NotAllowed("DATABASE_URL"))
  assert handler.prepare(seals(), ["KUMONREN_TOKEN"], [])
    == Error(handler.NotAllowed("KUMONREN_TOKEN"))
}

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
  let #(values, closed) = handler.opened_values(seals(), rows)
  assert closed == []
  assert values
    == dict.from_list([
      #("KUMONREN_MODEL", "m"),
      #("KUMONREN_MODEL_KEY", "sk-1"),
    ])
}

pub fn a_value_of_another_secret_counts_as_not_stored_and_is_named_test() -> Nil {
  let rows = [
    Row("KUMONREN_MODEL", "m", False),
    Row("KUMONREN_MODEL_KEY", "other", True),
    Row("KUMONREN_TELEGRAM_TOKEN", "sealed", True),
  ]
  assert handler.opened_values(seals(), rows)
    == #(
      dict.from_list([
        #("KUMONREN_MODEL", "m"),
        #("KUMONREN_TELEGRAM_TOKEN", "sk-1"),
      ]),
      ["KUMONREN_MODEL_KEY"],
    )
}

pub fn langfuse_project_keys_are_opened_for_effective_hub_settings_test() -> Nil {
  let url = "KUMONREN_LANGFUSE_URL"
  let public = "KUMONREN_LANGFUSE_PUBLIC_KEY"
  let secret = "KUMONREN_LANGFUSE_SECRET_KEY"
  let rows = [
    Row(url, "https://langfuse.internal", False),
    Row(public, public, True),
    Row(secret, secret, True),
  ]
  let seals =
    Seals(..seals(), open: fn(name, value) {
      case name == value {
        True -> Ok("opened-" <> name)
        False -> Error(ports.Unsealable)
      }
    })
  let assert #(values, []) = handler.opened_values(seals, rows)
  assert values
    == dict.from_list([
      #(url, "https://langfuse.internal"),
      #(public, "opened-" <> public),
      #(secret, "opened-" <> secret),
    ])
}

pub fn a_stored_name_outside_the_list_is_ignored_test() -> Nil {
  let rows = [Row("DATABASE_URL", "x", False)]
  assert handler.opened_values(seals(), rows) == #(dict.new(), [])
}

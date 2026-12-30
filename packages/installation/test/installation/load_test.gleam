import gleam/dict
import installation/domain.{type Row, Row}
import installation/load/handler
import installation/ports.{type Reader, type Seals, Reader, Seals}

fn seals() -> Seals {
  Seals(seal: fn(_, value) { Ok(value) }, open: fn(_, value) {
    case value {
      "sealed" -> Ok("sk-1")
      _ -> Error(ports.Unsealable)
    }
  })
}

fn reader(rows: List(Row)) -> Reader {
  Reader(revision: fn() { Ok(#(3, 2)) }, rows: fn() { Ok(rows) })
}

pub fn sealed_values_are_opened_test() -> Nil {
  let rows = [
    Row("KUMONREN_MODEL", "m", False),
    Row("KUMONREN_MODEL_KEY", "sealed", True),
  ]
  let assert Ok(found) = handler.handle(reader(rows), seals())
  assert found.revision == 3
  assert found.applied == 2
  assert found.values
    == dict.from_list([
      #("KUMONREN_MODEL", "m"),
      #("KUMONREN_MODEL_KEY", "sk-1"),
    ])
}

pub fn a_value_of_another_secret_fails_the_whole_load_test() -> Nil {
  let rows = [Row("KUMONREN_MODEL_KEY", "other", True)]
  assert handler.handle(reader(rows), seals()) == Error(handler.NotOpened)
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
  let assert Ok(found) = handler.handle(reader(rows), seals)
  assert found.values
    == dict.from_list([
      #(url, "https://langfuse.internal"),
      #(public, "opened-" <> public),
      #(secret, "opened-" <> secret),
    ])
}

pub fn a_stored_name_outside_the_list_is_ignored_test() -> Nil {
  let rows = [Row("DATABASE_URL", "x", False)]
  let assert Ok(found) = handler.handle(reader(rows), seals())
  assert found.values == dict.new()
}

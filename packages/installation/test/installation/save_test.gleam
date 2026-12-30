import gleam/list
import installation/domain.{Row}
import installation/ports.{type Seals, type Store, Seals, Store}
import installation/save/handler

fn seals() -> Seals {
  Seals(seal: fn(name, value) { Ok(name <> ":" <> value) }, open: fn(_, value) {
    Ok(value)
  })
}

/// Answers with the number of rows that were written.
fn store() -> Store {
  Store(write: fn(_, rows) {
    case
      list.all(rows, fn(row) { row != Row("KUMONREN_MODEL_KEY", "sk-1", False) })
    {
      True -> Ok(list.length(rows))
      False -> Error(ports.Broken("a key in clear"))
    }
  })
}

pub fn secrets_are_sealed_and_others_are_not_test() -> Nil {
  let written =
    Store(write: fn(replaced, rows) {
      assert replaced == ["KUMONREN_MODEL"]
      assert rows
        == [
          Row("KUMONREN_MODEL", "m", False),
          Row("KUMONREN_MODEL_KEY", "KUMONREN_MODEL_KEY:sk-1", True),
          Row("KUMONREN_TELEGRAM_TOKEN", "", False),
        ]
      Ok(7)
    })
  assert handler.handle(written, seals(), ["KUMONREN_MODEL"], [
      #("KUMONREN_MODEL", "m"),
      #("KUMONREN_MODEL_KEY", "sk-1"),
      #("KUMONREN_TELEGRAM_TOKEN", ""),
    ])
    == Ok(7)
}

pub fn langfuse_project_keys_are_both_sealed_under_their_respective_names_test() -> Nil {
  let url = "KUMONREN_LANGFUSE_URL"
  let public = "KUMONREN_LANGFUSE_PUBLIC_KEY"
  let secret = "KUMONREN_LANGFUSE_SECRET_KEY"
  let written =
    Store(write: fn(_, rows) {
      assert rows
        == [
          Row(url, "https://langfuse.internal", False),
          Row(public, public <> ":public-synthetic", True),
          Row(secret, secret <> ":secret-synthetic", True),
        ]
      Ok(8)
    })
  assert handler.handle(written, seals(), [url, public, secret], [
      #(url, "https://langfuse.internal"),
      #(public, "public-synthetic"),
      #(secret, "secret-synthetic"),
    ])
    == Ok(8)
}

pub fn a_name_outside_the_list_is_refused_test() -> Nil {
  assert handler.handle(store(), seals(), [], [#("DATABASE_URL", "x")])
    == Error(handler.NotAllowed("DATABASE_URL"))
  assert handler.handle(store(), seals(), ["KUMONREN_TOKEN"], [])
    == Error(handler.NotAllowed("KUMONREN_TOKEN"))
}

pub fn nothing_is_written_when_a_secret_cannot_be_sealed_test() -> Nil {
  let broken = Seals(..seals(), seal: fn(_, _) { Error(ports.Unsealable) })
  assert handler.handle(store(), broken, [], [#("KUMONREN_MODEL_KEY", "sk-1")])
    == Error(handler.NotSealed)
}

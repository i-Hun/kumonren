import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/company.{type Problem, Invalid, Missing}
import hub/support
import hub/transcription_setting
import models

fn all() -> List(#(String, String)) {
  [
    #("KUMONREN_TRANSCRIPTION_URL", "https://speech.example/v1"),
    #("KUMONREN_TRANSCRIPTION_KEY", "speech-key"),
    #("KUMONREN_TRANSCRIPTION_MODEL", "whisper-1"),
    #("KUMONREN_TRANSCRIPTION_PRICE", "6000"),
    #("KUMONREN_PRICE_VERSION", "test-1"),
  ]
}

fn read(
  settings: List(#(String, String)),
) -> Result(Option(models.Transcriber), Problem) {
  transcription_setting.read(support.reader(dict.from_list(settings)), [
    "secret-of-the-hub",
  ])
}

fn with(
  name: String,
  value: String,
) -> Result(Option(models.Transcriber), Problem) {
  read(list.key_set(all(), name, value))
}

pub fn all_of_them_or_none_test() -> Nil {
  let assert Ok(Some(_)) = read(all())
  assert read([]) == Ok(None)
  assert read([#("KUMONREN_PRICE_VERSION", "test-1")]) == Ok(None)
  // Compose passes empty values.
  assert read([#("KUMONREN_TRANSCRIPTION_URL", "")]) == Ok(None)
  list.each(
    [
      "KUMONREN_TRANSCRIPTION_URL", "KUMONREN_TRANSCRIPTION_KEY",
      "KUMONREN_TRANSCRIPTION_MODEL", "KUMONREN_TRANSCRIPTION_PRICE",
    ],
    fn(name) {
      assert with(name, "") == Error(Missing(name))
    },
  )
}

pub fn a_value_that_cannot_be_used_is_named_test() -> Nil {
  list.each(
    [
      #("KUMONREN_TRANSCRIPTION_URL", "speech.example"),
      #("KUMONREN_TRANSCRIPTION_KEY", "secret-of-the-hub"),
      #("KUMONREN_TRANSCRIPTION_KEY", "two words"),
      #("KUMONREN_TRANSCRIPTION_MODEL", "a model"),
      #("KUMONREN_TRANSCRIPTION_PRICE", "0"),
      #("KUMONREN_TRANSCRIPTION_PRICE", "0.006"),
    ],
    fn(bad) {
      assert with(bad.0, bad.1) == Error(Invalid(bad.0))
    },
  )
}

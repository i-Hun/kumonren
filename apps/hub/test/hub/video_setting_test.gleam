import gleam/dict
import gleam/list
import gleam/option.{None}
import hub/company.{type Problem, Invalid, Missing}
import hub/support
import hub/video_setting

const names = ["KUMONREN_VIDEO_GENERATION", "KUMONREN_VIDEO_ANALYSIS"]

fn all(prefix: String) -> List(#(String, String)) {
  [
    #(prefix <> "_URL", "https://videos.example/v1"),
    #(prefix <> "_KEY", "video-key"),
    #(prefix <> "_MODEL", "director-1"),
    #(prefix <> "_PRICE", "900000"),
    #("KUMONREN_PRICE_VERSION", "test-1"),
  ]
}

/// Whether the server of this prefix is there.
fn read(
  prefix: String,
  settings: List(#(String, String)),
) -> Result(Bool, Problem) {
  let get = support.reader(dict.from_list(settings))
  let secrets = ["secret-of-the-hub"]
  case prefix {
    "KUMONREN_VIDEO_GENERATION" ->
      video_setting.generation(get, secrets) |> there
    _ -> video_setting.analysis(get, secrets) |> there
  }
}

fn there(server: Result(option.Option(a), Problem)) -> Result(Bool, Problem) {
  case server {
    Ok(server) -> Ok(server != None)
    Error(problem) -> Error(problem)
  }
}

pub fn all_of_them_or_none_test() -> Nil {
  use prefix <- list.each(names)
  assert read(prefix, all(prefix)) == Ok(True)
  assert read(prefix, []) == Ok(False)
  // Compose passes empty values.
  assert read(prefix, [#(prefix <> "_URL", "")]) == Ok(False)
  list.each(list.take(all(prefix), 4), fn(setting) {
    assert read(prefix, list.key_set(all(prefix), setting.0, ""))
      == Error(Missing(setting.0))
  })
}

pub fn a_value_that_cannot_be_used_is_named_test() -> Nil {
  use prefix <- list.each(names)
  list.each(
    [
      #("_URL", "videos.example"),
      #("_KEY", "secret-of-the-hub"),
      #("_MODEL", "a model"),
      #("_PRICE", "0"),
      #("_PRICE", "0.9"),
    ],
    fn(bad) {
      let name = prefix <> bad.0
      assert read(prefix, list.key_set(all(prefix), name, bad.1))
        == Error(Invalid(name))
    },
  )
}

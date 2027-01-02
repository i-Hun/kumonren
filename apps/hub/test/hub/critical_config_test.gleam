import gleam/dict
import gleam/result
import hub/autonomy
import hub/config
import hub/support

// Uses only APIs available on main, so the same regression can run there.
pub fn critical_is_accepted_as_an_installation_setting_test() -> Nil {
  let settings =
    support.settings()
    |> dict.from_list
    |> dict.insert("KUMONREN_AUTONOMY", "critical")
  let actual =
    config.read(support.reader(settings))
    |> result.map(fn(config) { autonomy.text(config.autonomy) })
  assert actual == Ok("critical")
}

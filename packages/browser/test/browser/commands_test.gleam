import browser/commands
import gleam/list
import gleam/string

/// `execute/sync` runs where the page can override what a script calls.
pub fn no_script_runs_in_the_world_of_the_page_test() -> Nil {
  [
    commands.open("c", "https://site.test"),
    commands.where("c"),
    commands.read("c"),
    commands.describe("c", 1),
    commands.click("c", 1, ""),
    commands.type_text("c", 1, "a", True, ""),
    commands.sign_in("c", "https://site.test", "ann", "pw"),
    commands.screenshot("c"),
  ]
  |> list.each(fn(script) {
    assert !string.contains(script, "execute/sync")
    assert string.contains(script, "Page.createIsolatedWorld")
  })
}

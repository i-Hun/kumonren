import audit
import gleam/list
import gleam/string
import hub/host_preview
import hub/sandbox_record
import hub/support

pub fn a_preview_shows_what_each_rule_matches_test() -> Nil {
  use database <- support.with_database
  let logged = support.fresh("p") <> ".example.org"
  let assert Ok(Nil) =
    audit.record_action(database, sandbox_record.denied_host("shared", logged))
  let assert Ok(text) =
    host_preview.run(database, [
      "*.example.org, private:git.corp.example:8443,unused.example",
      "git.corp.example:8443",
      "git.corp.example",
    ])
  let lines = string.split(text, "\n")
  let assert [_, ..under] =
    list.drop_while(lines, fn(line) { line != "*.example.org" })
  assert list.contains(under, "  " <> logged)
  assert string.contains(
    text,
    "private:git.corp.example:8443\n  git.corp.example:8443",
  )
  assert string.contains(text, "unused.example\n  none of the hosts below")
  let assert [_, ..unmatched] =
    list.drop_while(lines, fn(line) { line != "matched by no rule:" })
  assert list.contains(unmatched, "  git.corp.example")
  assert !list.contains(unmatched, "  git.corp.example:8443")
}

pub fn a_wrong_rule_is_named_test() -> Nil {
  use database <- support.with_database
  assert host_preview.run(database, ["pypi.org,*.org"])
    == Error(host_preview.InvalidRule("*.org"))
  assert host_preview.run(database, []) == Error(host_preview.Usage)
}

pub fn a_host_is_read_as_the_gate_reads_it_test() -> Nil {
  use database <- support.with_database
  let assert Ok(text) =
    host_preview.run(database, ["a.example.net", "A.Example.net:443"])
  assert string.starts_with(text, "a.example.net\n  a.example.net")
  use wrong <- list.each(["https://a.example.net", "*.example.net", "a.net:0"])
  assert host_preview.run(database, ["a.example.net", wrong])
    == Error(host_preview.InvalidHost(wrong))
}

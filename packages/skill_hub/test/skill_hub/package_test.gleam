//// What an outside package gives: drafts, what is left out and why.

import gleam/bit_array
import gleam/int
import gleam/list
import gleam/string
import skill_hub.{type Entry, PackageRefusal}

fn file(path: String, text: String) -> Entry {
  skill_hub.file_entry(path, bit_array.from_string(text))
}

fn instructions(name: String) -> String {
  "---\nname: " <> name <> "\ndescription: Does " <> name <> ".\n---\nSteps.\n"
}

fn reasons(left_out: List(skill_hub.LeftOut)) -> List(#(String, String)) {
  list.map(left_out, fn(left) { #(left.path, left.reason) })
}

fn drafted(package: skill_hub.Package) -> List(#(String, List(String))) {
  list.map(package.skills, fn(skill) {
    #(skill.name, list.map(skill.files, fn(file) { file.path }))
  })
}

pub fn scripts_hooks_and_links_are_left_out_with_their_reason_test() -> Nil {
  let entries = [
    file("skill/SKILL.md", instructions("triage")),
    file("skill/notes.md", "Read this."),
    file("skill/scripts/run.sh", "echo"),
    file("skill/tool", "#!/bin/sh\n"),
    file("skill/helper.py", "print()"),
    file("skill/hooks/hooks.json", "{}"),
    file("skill/image.md", ""),
    file("skill/.env", "KEY=1"),
    skill_hub.file_entry("skill/data.csv", <<0xff, 0xfe>>),
    skill_hub.link_entry("skill/link.md"),
  ]
  let assert Ok(package) = skill_hub.read_package(entries, under: "")
  assert drafted(package) == [#("triage", ["SKILL.md", "notes.md"])]
  assert reasons(package.left_out)
    == [
      #("skill/.env", "bad_path"),
      #("skill/data.csv", "not_text"),
      #("skill/helper.py", "script"),
      #("skill/hooks/hooks.json", "hook"),
      #("skill/image.md", "empty"),
      #("skill/link.md", "link"),
      #("skill/scripts/run.sh", "script"),
      #("skill/tool", "script"),
    ]
}

pub fn a_plugin_gives_its_skills_and_lists_remote_servers_only_test() -> Nil {
  let servers =
    "{\"mcpServers\":{"
    <> "\"docs\":{\"type\":\"http\",\"url\":\"https://u:p@mcp.example.com/mcp?key=1\","
    <> "\"headers\":{\"Authorization\":\"secret\"}},"
    <> "\"local\":{\"command\":\"npx\",\"args\":[\"x\"]}}}"
  let entries = [
    file(".claude-plugin/plugin.json", "{\"name\":\"kit\"}"),
    file(".mcp.json", servers),
    file("skills/a/SKILL.md", instructions("a")),
    file("skills/b/SKILL.md", instructions("b")),
    file("commands/go.md", "Go."),
    file("hooks/hooks.json", "{}"),
  ]
  let assert Ok(package) = skill_hub.read_package(entries, under: "")
  assert drafted(package) == [#("a", ["SKILL.md"]), #("b", ["SKILL.md"])]
  assert list.map(package.servers, fn(server) {
      #(server.name, server.url, server.transport)
    })
    == [#("docs", "https://mcp.example.com/mcp", "http")]
  assert reasons(package.left_out)
    == [
      #(".mcp.json: local", "local_server"),
      #("commands/go.md", "outside_skill"),
      #("hooks/hooks.json", "hook"),
    ]
}

pub fn a_path_that_leaves_the_package_refuses_all_of_it_test() -> Nil {
  use path <- list.each([
    "../SKILL.md", "a/../../b.md", "/etc/x.md", "a\\b.md", "c:/x.md", "a//b.md",
  ])
  let entries = [file("SKILL.md", instructions("s")), file(path, "x")]
  assert skill_hub.read_package(entries, under: "")
    == Error(PackageRefusal("path_escape", path, []))
}

pub fn a_path_twice_refuses_the_package_test() -> Nil {
  let entries = [file("a.md", "x"), file("./a.md", "y")]
  assert skill_hub.read_package(entries, under: "")
    == Error(PackageRefusal("same_path", "./a.md", []))
}

pub fn too_many_skills_refuse_the_package_test() -> Nil {
  let entries =
    list.repeat(Nil, 51)
    |> list.index_map(fn(_, index) {
      let name = "s" <> int.to_string(index)
      file(name <> "/SKILL.md", instructions(name))
    })
  assert skill_hub.read_package(entries, under: "")
    == Error(PackageRefusal("too_many_skills", "", []))
}

pub fn too_large_and_too_many_files_leave_a_skill_out_test() -> Nil {
  let large = string.repeat("a", 600_000)
  let many =
    list.repeat(Nil, 100)
    |> list.index_map(fn(_, index) {
      file("many/" <> int.to_string(index) <> ".md", "x")
    })
  let entries = [
    file("big/SKILL.md", instructions("big")),
    file("big/all.md", large),
    file("big/more.md", large),
    file("many/SKILL.md", instructions("many")),
    ..many
  ]
  let assert Error(PackageRefusal("nothing_to_import", "", left_out)) =
    skill_hub.read_package(entries, under: "")
  assert reasons(left_out)
    == [#("big/SKILL.md", "too_large"), #("many/SKILL.md", "too_many_files")]
}

pub fn only_the_named_directory_is_read_test() -> Nil {
  let entries = [
    file("one/SKILL.md", instructions("one")),
    file("two/SKILL.md", instructions("two")),
  ]
  let assert Ok(package) = skill_hub.read_package(entries, under: "two")
  assert drafted(package) == [#("two", ["SKILL.md"])]
}

pub fn a_skill_without_a_usable_name_is_left_out_test() -> Nil {
  let entries = [
    file("Bad Name/SKILL.md", "Words only."),
    file("good/SKILL.md", "Words only."),
  ]
  let assert Ok(package) = skill_hub.read_package(entries, under: "")
  assert drafted(package) == [#("good", ["SKILL.md"])]
  assert reasons(package.left_out) == [#("Bad Name/SKILL.md", "no_name")]
}

fn left_of(entries: List(Entry)) -> List(#(String, String)) {
  let assert Error(PackageRefusal("nothing_to_import", "", left_out)) =
    skill_hub.read_package(entries, under: "")
  reasons(left_out)
}

pub fn a_map_of_servers_without_a_wrapper_is_read_test() -> Nil {
  let entries = [
    file(
      ".mcp.json",
      "{\"linear\":{\"type\":\"http\",\"url\":\"https://x/mcp\"}}",
    ),
  ]
  let assert Ok(package) = skill_hub.read_package(entries, under: "")
  assert list.map(package.servers, fn(server) { server.name }) == ["linear"]
}

pub fn a_manifest_names_another_file_and_its_hooks_are_reported_test() -> Nil {
  let entries = [
    file(
      "kit/.claude-plugin/plugin.json",
      "{\"mcpServers\":\"./servers.json\",\"hooks\":{}}",
    ),
    file(
      "kit/servers.json",
      "{\"mcpServers\":{\"a\":{\"url\":\"https://x/a\"},\"b\":{\"command\":[\"x\"]}}}",
    ),
    file("kit/skills/s/SKILL.md", instructions("s")),
  ]
  let assert Ok(package) = skill_hub.read_package(entries, under: "")
  assert list.map(package.servers, fn(server) { server.url }) == ["https://x/a"]
  assert reasons(package.left_out)
    == [
      #("kit/.claude-plugin/plugin.json: hooks", "hook"),
      #("kit/servers.json", "outside_skill"),
      #("kit/servers.json: b", "local_server"),
    ]
}

pub fn what_cannot_be_read_of_a_manifest_is_reported_test() -> Nil {
  assert left_of([file(".mcp.json", "[[[[")])
    == [#(".mcp.json", "unreadable_manifest")]
  assert left_of([file(".mcp.json", string.repeat(" ", 200_001))])
    == [#(".mcp.json", "too_large")]
  let unseen =
    "{\"a\\u0000\":{\"url\":\"https://x\"},\"b\":{\"url\":\"https://x/\\u202e\"}}"
  assert left_of([file(".mcp.json", unseen)])
    == [
      #(".mcp.json", "unreadable_server"),
      #(".mcp.json: b", "unreadable_server"),
    ]
}

pub fn many_servers_are_cut_and_the_rest_reported_test() -> Nil {
  let servers =
    list.repeat(Nil, 20_000)
    |> list.index_map(fn(_, index) {
      let name = int.to_string(index)
      "\"" <> name <> "\":{\"url\":\"https://x/" <> name <> "\"}"
    })
    |> list.take(3000)
    |> string.join(",")
  let entries = [file(".mcp.json", "{" <> servers <> "}")]
  let assert Ok(package) = skill_hub.read_package(entries, under: "")
  assert list.length(package.servers) == 50
  assert list.any(package.left_out, fn(left) {
    left.reason == "too_many_servers"
  })
}

pub fn a_large_or_binary_file_is_left_out_unread_test() -> Nil {
  let entries = [
    file("SKILL.md", instructions("s")),
    file("large.md", string.repeat("a", 1_100_000)),
    file("zero.md", "a\u{0}b"),
  ]
  let assert Ok(package) = skill_hub.read_package(entries, under: "")
  assert reasons(package.left_out)
    == [#("large.md", "too_large"), #("zero.md", "not_text")]
}

pub fn a_path_that_cannot_be_shown_refuses_the_package_test() -> Nil {
  use path <- list.each([
    string.repeat("a", 501),
    "a\u{202e}.md",
    "a\nb.md",
    "a\rb.md",
  ])
  assert skill_hub.read_package([file(path, "x")], under: "")
    == Error(PackageRefusal("unreadable_path", "", []))
}

pub fn the_named_directory_names_a_skill_at_its_top_test() -> Nil {
  let entries = [file("skills/pdf/SKILL.md", "Words only.")]
  let assert Ok(package) = skill_hub.read_package(entries, under: "skills/pdf")
  assert drafted(package) == [#("pdf", ["SKILL.md"])]
}

pub fn a_file_that_many_plugins_name_is_read_once_test() -> Nil {
  let plugins =
    list.repeat(Nil, 100)
    |> list.index_map(fn(_, index) {
      file(
        int.to_string(index) <> "/.claude-plugin/plugin.json",
        "{\"mcpServers\":[\"./s.json\",\"./s.json\"]}",
      )
    })
  let servers = file("0/s.json", "{\"a\":{\"command\":\"x\"}}")
  let left_out = left_of([servers, ..plugins])
  // 50 manifests are read; the rest is said to be too much.
  assert list.count(left_out, fn(left) { left.1 == "local_server" }) <= 1
  assert list.any(left_out, fn(left) { left.1 == "too_large" })
}

pub fn a_named_file_that_is_not_there_is_reported_and_hooks_stay_test() -> Nil {
  let commands =
    list.repeat(Nil, 300)
    |> list.index_map(fn(_, index) {
      "\"s" <> int.to_string(index) <> "\":{\"command\":\"x\"}"
    })
    |> string.join(",")
  let entries = [
    file(
      ".claude-plugin/plugin.json",
      "{\"mcpServers\":\"./my.mcp.json\",\"hooks\":{}}",
    ),
    file("my.mcp.json", "{" <> commands <> "}"),
  ]
  let left_out = left_of(entries)
  assert list.contains(left_out, #(".claude-plugin/plugin.json: hooks", "hook"))
  assert list.contains(left_out, #("", "report_cut"))
  let missing = [
    file(".claude-plugin/plugin.json", "{\"mcpServers\":\"./cfg/.mcp.json\"}"),
  ]
  assert left_of(missing) == [#("cfg/.mcp.json", "unreadable_manifest")]
}

pub fn a_named_file_with_an_unseen_path_is_not_repeated_test() -> Nil {
  let manifest = "{\"mcpServers\":\"x\\u0000\\u202ey\"}"
  assert left_of([file(".claude-plugin/plugin.json", manifest)])
    == [#(".claude-plugin/plugin.json", "unreadable_manifest")]
}

pub fn a_named_file_with_a_return_or_of_many_bytes_is_not_repeated_test() -> Nil {
  use path <- list.each(["x\\ry", "a" <> string.repeat("\u{301}", 300)])
  let manifest = "{\"mcpServers\":\"" <> path <> "\"}"
  assert left_of([file(".claude-plugin/plugin.json", manifest)])
    == [#(".claude-plugin/plugin.json", "unreadable_manifest")]
}

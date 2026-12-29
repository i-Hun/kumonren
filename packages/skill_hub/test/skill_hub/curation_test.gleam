//// The rules of the curator: settings within bounds, and the guard that lets a
//// rebuilt or merged skill lose nothing silently.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import skill_curation
import skill_curator
import skill_hub

const skill_md =
  "---\nname: notes\ndescription: Keeps notes.\n---\n# Notes\nAlways date a note.\nAsk before deleting.\n"

fn old() -> List(skill_hub.File) {
  [skill_hub.File("SKILL.md", skill_md)]
}

fn answer(
  files: List(#(String, String)),
  merged: List(#(String, String)),
  removed: List(#(String, String, String)),
) -> String {
  json.object([
    #(
      "files",
      json.array(files, fn(file) {
        json.object([
          #("path", json.string(file.0)),
          #("text", json.string(file.1)),
        ])
      }),
    ),
    #(
      "merged",
      json.array(merged, fn(pair) {
        json.object([
          #("old", json.string(pair.0)),
          #("new", json.string(pair.1)),
        ])
      }),
    ),
    #(
      "removed",
      json.array(removed, fn(gone) {
        json.object([
          #("line", json.string(gone.0)),
          #("reason", json.string(gone.1)),
          #("evidence", json.string(gone.2)),
        ])
      }),
    ),
    #("unchecked", json.array(["The office hours."], json.string)),
  ])
  |> json.to_string
}

const front = "---\nname: notes\ndescription: Keeps notes.\n---\n"

fn judge(
  text: String,
) -> Result(skill_curator.Accepted, skill_curation.Rejection) {
  skill_curator.judge(
    "notes",
    old(),
    text,
    inventory: "tools: tasks",
    target: 200,
  )
}

pub fn moved_lines_are_accepted_and_reported_test() -> Nil {
  let core = front <> "# Notes\nSee [dating](docs/dating.md).\n"
  let detail = "Always date a note.\nAsk before deleting.\n"
  let assert Ok(accepted) =
    judge(answer([#("SKILL.md", core), #("docs/dating.md", detail)], [], []))
  assert list.map(accepted.files, fn(file) { file.path })
    == ["SKILL.md", "docs/dating.md"]
  assert accepted.report.unchecked == ["The office hours."]
  assert list.any(accepted.report.moved, string.contains(_, "docs/dating.md"))
}

pub fn a_line_that_just_disappears_is_refused_test() -> Nil {
  let core = front <> "# Notes\nAlways date a note.\n"
  let assert Error(skill_curation.Rejection(reason)) =
    judge(answer([#("SKILL.md", core)], [], []))
  assert string.contains(reason, "Ask before deleting.")
}

pub fn a_merged_or_removed_line_needs_its_text_and_evidence_test() -> Nil {
  let core = front <> "# Notes\nDate notes; ask before deleting.\n"
  let merged = [
    #("Always date a note.", "Date notes"),
    #("Ask before deleting.", "ask before deleting"),
  ]
  let assert Ok(accepted) = judge(answer([#("SKILL.md", core)], merged, []))
  assert list.length(accepted.report.merged) == 2
  let assert Error(_) =
    judge(
      answer([#("SKILL.md", core)], [#("Always date a note.", "not there")], []),
    )
  let kept = front <> "# Notes\nAlways date a note.\n"
  let gone = fn(reason, evidence) {
    judge(
      answer([#("SKILL.md", kept)], [], [
        #("Ask before deleting.", reason, evidence),
      ]),
    )
  }
  let assert Ok(_) = gone("The tool tasks asks itself.", "tools: tasks")
  let assert Error(_) = gone("", "tools: tasks")
  let assert Error(_) = gone("Old.", "")
  let assert Error(_) = gone("Old.", "no such evidence")
  Nil
}

pub fn a_large_broken_or_unchecked_bundle_is_refused_test() -> Nil {
  let body = "# Notes\nAlways date a note.\nAsk before deleting.\n"
  let assert Error(skill_curation.Rejection(large)) =
    judge(
      answer([#("SKILL.md", front <> body <> string.repeat("x", 200))], [], []),
    )
  assert string.contains(large, "target")
  let assert Error(skill_curation.Rejection(broken)) =
    judge(answer([#("SKILL.md", front <> body <> "[a](docs/a.md)\n")], [], []))
  assert string.contains(broken, "docs/a.md")
  let assert Error(_) =
    judge(answer([#("SKILL.md", body), #("run.sh", "ls")], [], []))
  let assert Error(_) = judge("not json")
  Nil
}

pub fn a_link_is_resolved_from_its_file_test() -> Nil {
  let core =
    front
    <> "# Notes\n[more](docs/a.md#top) [web](https://example.org/x) [here](#notes)\n"
  let a =
    "Always date a note.\nAsk before deleting.\n\n[back](../SKILL.md) [b](b.md)\n"
  let b = "[ref]: ../SKILL.md\n"
  let assert Ok(_) =
    judge(
      answer(
        [#("SKILL.md", core), #("docs/a.md", a), #("docs/b.md", b)],
        [],
        [],
      ),
    )
  Nil
}

pub fn an_owner_sets_numbers_and_the_installation_switches_off_test() -> Nil {
  let unset = skill_curation.unset
  let defaults = skill_curation.effective(unset, unset)
  assert defaults
    == skill_curation.Settings(
      curation: True,
      merging: True,
      rebuild: True,
      limit_bytes: 20_000,
      target_bytes: 18_000,
      every_hours: 24,
      stale_days: 30,
      archive_days: 90,
      model: "",
    )
  let installation =
    skill_curation.Overrides(
      ..unset,
      merging: Some(False),
      rebuild: Some(True),
      limit_bytes: Some(30_000),
    )
  let own =
    skill_curation.Overrides(
      ..unset,
      merging: Some(True),
      rebuild: Some(False),
      limit_bytes: Some(10_000),
    )
  let found = skill_curation.effective(installation, own)
  assert !found.merging
  assert !found.rebuild
  assert found.limit_bytes == 10_000
  // The pair is kept: the target stays below nine tenths of the limit.
  assert found.target_bytes == 9000
  let late =
    skill_curation.effective(
      skill_curation.Overrides(..unset, stale_days: Some(200)),
      skill_curation.Overrides(..unset, archive_days: Some(100)),
    )
  assert late.stale_days == 99
}

pub fn settings_outside_their_bounds_are_named_test() -> Nil {
  let unset = skill_curation.unset
  let check = skill_curation.check
  assert check(unset) == Ok(Nil)
  assert check(skill_curation.Overrides(..unset, limit_bytes: Some(3999)))
    == Error(skill_curation.OutOfBounds("limit_bytes"))
  assert check(skill_curation.Overrides(..unset, limit_bytes: Some(200_001)))
    == Error(skill_curation.OutOfBounds("limit_bytes"))
  assert check(skill_curation.Overrides(..unset, target_bytes: Some(1999)))
    == Error(skill_curation.OutOfBounds("target_bytes"))
  assert check(
      skill_curation.Overrides(
        ..unset,
        limit_bytes: Some(10_000),
        target_bytes: Some(9001),
      ),
    )
    == Error(skill_curation.OutOfBounds("target_bytes"))
  assert check(skill_curation.Overrides(..unset, every_hours: Some(721)))
    == Error(skill_curation.OutOfBounds("every_hours"))
  assert check(skill_curation.Overrides(..unset, stale_days: Some(0)))
    == Error(skill_curation.OutOfBounds("stale_days"))
  assert check(
      skill_curation.Overrides(
        ..unset,
        stale_days: Some(40),
        archive_days: Some(40),
      ),
    )
    == Error(skill_curation.OutOfBounds("archive_days"))
  assert check(skill_curation.Overrides(..unset, limit_bytes: None)) == Ok(Nil)
}

const deploy = "## Prod\n\ndelete: false\n\n## Test\n\ndelete: true\n"

fn rebuild(
  old: List(#(String, String)),
  new: List(#(String, String)),
) -> Result(skill_curator.Accepted, skill_curation.Rejection) {
  skill_curator.judge(
    "notes",
    list.map(old, fn(file) { skill_hub.File(file.0, file.1) }),
    answer(new, [], []),
    inventory: "",
    target: 2000,
  )
}

pub fn a_file_that_is_not_markdown_keeps_its_path_and_bytes_test() -> Nil {
  let md = front <> "# Notes\nRead data/limits.csv.\n"
  let old = [#("SKILL.md", md), #("data/limits.csv", "disk,1\n")]
  let assert Ok(accepted) = rebuild(old, [#("SKILL.md", md)])
  assert list.contains(
    accepted.files,
    skill_hub.File("data/limits.csv", "disk,1\n"),
  )
  let assert Error(_) =
    rebuild(old, [#("SKILL.md", md), #("data/limits.csv", "disk,2\n")])
  Nil
}

pub fn a_value_does_not_change_its_section_test() -> Nil {
  let old = [#("SKILL.md", front <> deploy)]
  let swapped = "## Prod\n\ndelete: true\n\n## Test\n\ndelete: false\n"
  let assert Error(_) = rebuild(old, [#("SKILL.md", front <> swapped)])
  let core = front <> "See [prod](prod.md) and [test](test.md).\n"
  let assert Ok(_) =
    rebuild(old, [
      #("SKILL.md", core),
      #("prod.md", "## Prod\ndelete: false\n"),
      #("test.md", "## Test\ndelete: true\n"),
    ])
  Nil
}

pub fn the_lines_of_a_block_keep_their_order_test() -> Nil {
  let old = [#("SKILL.md", front <> "First stop it.\nThen remove it.\n")]
  let assert Error(_) =
    rebuild(old, [
      #("SKILL.md", front <> "Then remove it.\nFirst stop it.\n"),
    ])
  Nil
}

/// Each old body with its two values swapped is refused.
fn swapped_is_refused(body: String) -> Nil {
  let swapped =
    body
    |> string.replace("delete: false", "delete: maybe")
    |> string.replace("delete: true", "delete: false")
    |> string.replace("delete: maybe", "delete: true")
  let assert Ok(_) =
    rebuild([#("SKILL.md", front <> body)], [#("SKILL.md", front <> body)])
  let assert Error(_) =
    rebuild([#("SKILL.md", front <> body)], [#("SKILL.md", front <> swapped)])
  Nil
}

pub fn a_value_does_not_change_its_first_level_section_test() -> Nil {
  swapped_is_refused("# Prod\n\ndelete: false\n\n# Test\n\ndelete: true\n")
  swapped_is_refused(" # Prod\ndelete: false\n # Test\ndelete: true\n")
}

pub fn equal_subsections_are_told_apart_by_the_section_above_test() -> Nil {
  swapped_is_refused(
    "# Prod\n## Database\ndelete: false\n# Test\n## Database\ndelete: true\n",
  )
}

pub fn a_setext_heading_names_a_section_test() -> Nil {
  swapped_is_refused(
    "Prod\n===\n\ndelete: false\n\nTest\n===\n\ndelete: true\n",
  )
  swapped_is_refused(
    "Prod\n---\n\ndelete: false\n\nTest\n---\n\ndelete: true\n",
  )
}

pub fn a_section_moves_to_a_linked_file_with_its_path_test() -> Nil {
  let prod = "# Prod\n## Database\ndelete: false\n"
  let test_ = "Test\n===\ndelete: true\n"
  let core = front <> "See [prod](prod.md) and [test](test.md).\n"
  let assert Ok(_) =
    rebuild([#("SKILL.md", front <> prod <> "\n" <> test_)], [
      #("SKILL.md", core),
      #("prod.md", prod),
      #("test.md", test_),
    ])
  // One section stays behind and is then the only title of its file.
  let assert Ok(_) =
    rebuild([#("SKILL.md", front <> prod <> "\n" <> test_)], [
      #("SKILL.md", front <> test_ <> "See [prod](prod.md).\n"),
      #("prod.md", prod),
    ])
  // Two titled files become sections of one.
  let assert Ok(_) =
    rebuild([#("SKILL.md", front <> prod), #("test.md", test_)], [
      #("SKILL.md", front <> prod <> "\n" <> test_),
      #("test.md", test_),
    ])
  Nil
}

pub fn rules_front_matter_and_code_name_no_section_test() -> Nil {
  let files = fn(body) {
    [#("SKILL.md", front <> "See [a](a.md).\n"), #("a.md", body)]
  }
  // Each pair moves a line past something that only looks like a heading.
  use #(old, new) <- list.each([
    #("---\nkind: a\n---\nStop it.\n", "---\nkind: a\n---\n\nStop it.\n"),
    #("Stop it.\n\n---\n", "---\n\nStop it.\n"),
    #("- one\n---\nStop it.\n", "- one\n---\n\nStop it.\n"),
    #("~~~\n# no\n~~~\n\nStop it.\n", "Stop it.\n\n~~~\n# no\n~~~\n"),
    #("```\nno\n===\n```\n\nStop it.\n", "Stop it.\n\n```\nno\n===\n```\n"),
  ])
  let assert Ok(_) = rebuild(files(old), files(new))
  Nil
}

pub fn the_title_of_an_older_linked_file_names_its_section_test() -> Nil {
  let core = front <> "See [prod](prod.md) and [test](test.md).\n"
  let files = fn(prod, test_) {
    [#("SKILL.md", core), #("prod.md", prod), #("test.md", test_)]
  }
  let old = files("# Prod\ndelete: false\n", "# Test\ndelete: true\n")
  let assert Ok(_) = rebuild(old, old)
  let assert Error(_) =
    rebuild(old, files("# Prod\ndelete: true\n", "# Test\ndelete: false\n"))
  // Nor does a line of SKILL.md move under the title of such a file.
  let assert Error(_) =
    rebuild(
      [#("SKILL.md", core <> "Stop it.\n"), #("prod.md", "# Prod\nWait.\n")],
      [#("SKILL.md", core), #("prod.md", "# Prod\nWait.\nStop it.\n")],
    )
  // Its section may come back into SKILL.md, and a new file may take one.
  let assert Ok(_) =
    rebuild(old, [
      #("SKILL.md", core <> "## Prod\ndelete: false\n"),
      #("prod.md", "# Prod\n"),
      #("test.md", "# Test\ndelete: true\n"),
    ])
  let assert Ok(_) =
    rebuild([#("SKILL.md", front <> "Stop it.\n")], [
      #("SKILL.md", front <> "See [stop](stop.md).\n"),
      #("stop.md", "# Stopping\nStop it.\n"),
    ])
  Nil
}

//// The check of a skill, without a database.

import gleam/int
import gleam/list
import gleam/string
import skill_hub/bundle
import skill_hub/check
import skill_hub/domain.{
  type Problem, BadPath, EmptyFile, FieldInvalid, FieldMissing, FieldUnknown,
  File, Finding, FormatNotAllowed, FrontMatterTooLong, FrontMatterUnreadable,
  HiddenCharacter, NoFrontMatter, NoInstructions, NotASkill, OtherName,
  PathTaken, Script, TooManyFiles,
}
import skill_hub/fake

const none = domain.Offered([], [])

fn check(files: List(domain.File)) -> List(domain.Finding) {
  case check.text("month-report", bundle.encode(files), none) {
    Ok(_) -> []
    Error(findings) -> findings
  }
}

/// What the check says about one more file beside good instructions.
fn beside(path: String, text: String) -> List(Problem) {
  check([File("SKILL.md", fake.instructions), File(path, text)])
  |> list.map(fn(finding) {
    assert finding.file == path
    finding.problem
  })
}

/// What the check says about these fields.
fn fields(text: String) -> List(Problem) {
  check([File("SKILL.md", "---\n" <> text <> "\n---\nDo it.\n")])
  |> list.map(fn(finding) {
    assert finding.file == "SKILL.md"
    finding.problem
  })
}

const good = "name: month-report\ndescription: Makes a report."

pub fn a_good_skill_gets_a_card_test() -> Nil {
  assert check.text("month-report", bundle.encode(fake.files()), none)
    == Ok(fake.card)
}

pub fn equal_files_in_another_order_are_an_equal_text_test() -> Nil {
  let files = fake.files()
  assert bundle.encode(list.reverse(files)) == bundle.encode(files)
  assert check.files(bundle.encode(files)) == files
}

pub fn a_text_of_another_kind_is_not_a_skill_test() -> Nil {
  use text <- list.each([
    "", "a", "{}", "[]", "{\"format\":2,\"files\":[]}",
    "{\"format\":1,\"files\":[{\"path\":\"SKILL.md\"}]}",
  ])
  assert check.text("month-report", text, none)
    == Error([Finding("", NotASkill)])
  assert check.files(text) == []
}

pub fn instructions_are_at_the_top_test() -> Nil {
  assert check([]) == [Finding("SKILL.md", NoInstructions)]
  assert check([File("docs/SKILL.md", fake.instructions)])
    == [Finding("SKILL.md", NoInstructions)]
  assert check([File("skill.md", fake.instructions)])
    == [Finding("SKILL.md", NoInstructions)]
}

pub fn only_text_formats_are_allowed_test() -> Nil {
  use path <- list.each([
    "run.sh", "run.py", "run.js", "logo.png", "logo.svg", "page.html",
    "a.md.exe", "Makefile", "bin/tool", "md",
  ])
  assert beside(path, "a") == [FormatNotAllowed]
}

pub fn every_listed_format_is_allowed_test() -> Nil {
  use path <- list.each([
    "a.md", "a.txt", "a.csv", "a.tsv", "a.json", "a.yaml", "a.yml", "a.toml",
    "a.xml", "A.MD", "docs/more/a-b_c.1.md",
  ])
  assert beside(path, "a") == []
}

pub fn a_path_stays_inside_the_skill_test() -> Nil {
  use path <- list.each([
    "../a.md",
    "docs/../../a.md",
    "/etc/a.md",
    "docs//a.md",
    "./a.md",
    ".a.md",
    ".git/a.md",
    "a b.md",
    "docs\\a.md",
    "a\n.md",
    "é.md",
    "docs.md/a.md",
    string.repeat("a", 198) <> ".md",
  ])
  assert beside(path, "a") == [BadPath]
}

pub fn two_files_never_share_a_place_test() -> Nil {
  assert check([
      File("SKILL.md", fake.instructions),
      File("docs/a.md", "a"),
      File("Docs/A.md", "b"),
    ])
    |> list.map(fn(finding) { finding.problem })
    == [PathTaken]
  assert check([
      File("SKILL.md", fake.instructions),
      File("SKILL.md", fake.instructions),
    ])
    == [Finding("SKILL.md", PathTaken)]
}

pub fn a_file_that_asks_for_an_interpreter_is_a_script_test() -> Nil {
  assert beside("run.txt", "#!/bin/sh\nrm -r /\n") == [Script]
}

pub fn an_empty_file_is_refused_test() -> Nil {
  assert beside("a.md", "") == [EmptyFile]
  assert beside("a.md", " \n") == [EmptyFile]
}

pub fn a_person_sees_every_character_test() -> Nil {
  let with = fn(code) {
    let assert Ok(codepoint) = string.utf_codepoint(code)
    beside("a.md", "a" <> string.from_utf_codepoints([codepoint]) <> "b")
  }
  list.each(
    [
      0x00, 0x1B, 0x7F, 0x9F, 0xAD, 0x200B, 0x200E, 0x2028, 0x202E, 0x2066,
      0xFEFF, 0xE0041, 0xE01EF,
    ],
    fn(code) {
      assert with(code) == [HiddenCharacter(code)]
    },
  )
  list.each([0x09, 0x0A, 0x0D, 0x200C, 0x200D, 0x416, 0x1F600], fn(code) {
    assert with(code) == []
  })
}

pub fn a_heap_of_files_is_refused_at_once_test() -> Nil {
  let files = fn(count) {
    int.range(from: 1, to: count + 1, with: [], run: fn(files, number) {
      [File("a" <> int.to_string(number) <> ".md", "a"), ..files]
    })
  }
  assert check([File("SKILL.md", fake.instructions), ..files(99)]) == []
  assert check([File("SKILL.md", fake.instructions), ..files(100)])
    == [Finding("", TooManyFiles(100))]
}

pub fn every_problem_is_named_at_once_test() -> Nil {
  assert check([
      File("SKILL.md", "---\nname: other\ndescription: a\n---\n"),
      File("run.sh", "#!/bin/sh"),
    ])
    == [
      Finding("SKILL.md", OtherName("other")),
      Finding("run.sh", FormatNotAllowed),
      Finding("run.sh", Script),
    ]
}

pub fn front_matter_is_needed_test() -> Nil {
  use text <- list.each([
    "# Steps",
    "---\n" <> good,
    "---\n---\nDo it.",
    "\n---\n" <> good <> "\n---\n",
  ])
  assert check([File("SKILL.md", text)]) == [Finding("SKILL.md", NoFrontMatter)]
}

pub fn front_matter_with_windows_lines_is_read_test() -> Nil {
  let text = string.replace(fake.instructions, "\n", "\r\n")
  assert check([File("SKILL.md", text)]) == []
}

pub fn all_known_fields_are_accepted_test() -> Nil {
  assert fields(
      good
      <> "\nlicense: MIT\ncompatibility: \"needs tables\"\nmetadata:\n  author: ann\n  version: 1.2",
    )
    == []
  assert fields("name: month-report\ndescription: >\n  Makes\n  a report.")
    == []
}

pub fn a_field_never_gives_a_right_test() -> Nil {
  assert fields(good <> "\nallowed-tools: Bash")
    == [FieldUnknown("allowed-tools")]
  assert fields(good <> "\nhooks:\n  start: run.sh") == [FieldUnknown("hooks")]
}

pub fn name_and_description_are_needed_test() -> Nil {
  assert fields("license: MIT")
    == [FieldMissing("name"), FieldMissing("description")]
}

pub fn wrong_values_are_named_test() -> Nil {
  let name = fn(name) { fields("name: " <> name <> "\ndescription: a") }
  list.each(
    ["2024", "Month", "-a", "a-", "a--b", "a_b", "[a]", string.repeat("a", 65)],
    fn(value) {
      assert name(value) == [FieldInvalid("name")]
    },
  )
  let description = fn(text) {
    fields("name: month-report\ndescription: " <> text)
  }
  assert description(string.repeat("a", 1024)) == []
  list.each(
    ["", "\"\"", "7", "{a: b}", string.repeat("a", 1025), "\"a\\u202Eb\""],
    fn(value) {
      assert description(value) == [FieldInvalid("description")]
    },
  )
  assert fields(good <> "\nlicense: [MIT]") == [FieldInvalid("license")]
  assert fields(good <> "\nmetadata: a") == [FieldInvalid("metadata")]
  assert fields(good <> "\nmetadata:\n  a: [b]") == [FieldInvalid("metadata")]
}

pub fn unclear_yaml_is_refused_test() -> Nil {
  use text <- list.each([
    "- a",
    "just words",
    good <> "\nname: other",
    good <> "\nlicense: \"MIT",
    "name: &a month-report\ndescription: *a",
  ])
  assert fields(text) == [FrontMatterUnreadable]
}

pub fn long_front_matter_is_not_parsed_test() -> Nil {
  assert fields(good <> "\n#" <> string.repeat("a", 16_000))
    == [FrontMatterTooLong(16_000)]
}

pub fn the_skill_has_the_name_of_its_record_test() -> Nil {
  assert fields("name: year-report\ndescription: a")
    == [OtherName("year-report")]
}

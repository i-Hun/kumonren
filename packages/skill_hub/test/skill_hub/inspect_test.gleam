//// Behaviour of the inspect slice with a fake store.

import skill_hub
import skill_hub/domain
import skill_hub/fake
import skill_hub/ports

fn inspect(
  store: skill_hub.Store,
) -> Result(skill_hub.Inspection, skill_hub.Refusal) {
  skill_hub.inspect(
    store,
    scopes: ["team/finance"],
    scope: "team/finance",
    name: "month-report",
    version: 2,
  )
}

fn holding(stored: domain.Stored) -> skill_hub.Store {
  ports.Store(..fake.unreachable(), read_version: fn(key, version) {
    assert key == fake.key
    assert version == 2
    Ok(stored)
  })
}

pub fn a_good_version_has_no_findings_test() -> Nil {
  let assert Ok(found) = inspect(holding(fake.stored(fake.files())))
  assert found.sha256 == "abc"
  assert found.findings == []
  assert found.files
    == [
      skill_hub.File("SKILL.md", fake.instructions),
      skill_hub.File("tables/rates.csv", "currency,rate\neur,1\n"),
    ]
}

pub fn findings_come_with_the_files_test() -> Nil {
  let stored = fake.stored([domain.File("run.sh", "a\u{202E}b")])
  assert inspect(holding(stored))
    == Ok(
      skill_hub.Inspection(
        sha256: "abc",
        files: [skill_hub.File("run.sh", "a\u{202E}b")],
        findings: [
          skill_hub.Finding("SKILL.md", "no_instructions", ""),
          skill_hub.Finding("run.sh", "format_not_allowed", ""),
          skill_hub.Finding("run.sh", "hidden_character", "U+202E"),
        ],
      ),
    )
}

pub fn a_foreign_text_is_one_finding_test() -> Nil {
  let stored = domain.Stored(version: 2, sha256: "abc", text: "text")
  assert inspect(holding(stored))
    == Ok(
      skill_hub.Inspection(sha256: "abc", files: [], findings: [
        skill_hub.Finding("", "not_a_skill", ""),
      ]),
    )
}

pub fn a_refusal_of_the_registry_is_passed_on_test() -> Nil {
  assert inspect(fake.unreachable()) == Error(skill_hub.Refused(fake.unused))
}

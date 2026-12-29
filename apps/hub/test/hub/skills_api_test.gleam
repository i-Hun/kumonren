//// What a person may not see or do with a skill through the API.

import gleam/http.{Get}
import gleam/http/request as http_request
import gleam/list
import gleam/string
import hub/skill_support

pub fn a_skill_of_another_team_looks_missing_test() -> Nil {
  use skills <- skill_support.with_skills
  let theirs = skills.foreign
  let missing = #(404, "{\"error\":\"unknown_skill\"}")
  let path = "/" <> skills.name
  use request <- list.each([
    skill_support.call(Get, path, theirs),
    skill_support.call(Get, path <> "/history", theirs),
    skill_support.call(Get, path <> "/versions/1", theirs),
    skill_support.save_request(skills, theirs, "2", "Mine now."),
    skill_support.step_request(
      skills,
      theirs,
      "1",
      "submit",
      skills.foreign_sha256,
    ),
    skill_support.use_request(skills, theirs, 1, 1),
  ])
  assert skill_support.send(skills, request) == missing
}

pub fn a_skill_of_another_team_is_in_no_list_test() -> Nil {
  use skills <- skill_support.with_skills
  let search =
    skill_support.call(Get, "", skill_support.mine)
    |> http_request.set_query([#("words", skills.name)])
  let assert #(200, listed) = skill_support.send(skills, search)
  assert !string.contains(listed, skills.foreign)
}

pub fn a_member_sends_to_review_and_decides_nothing_test() -> Nil {
  use skills <- skill_support.with_skills
  let sha256 = skill_support.submitted(skills, skills.team, "1", "Of the team.")
  let forbidden = #(403, "{\"error\":\"forbidden\"}")
  use request <- list.each([
    skill_support.step_request(skills, skills.team, "1", "publish", sha256),
    skill_support.step_request(skills, skills.team, "1", "reject", sha256),
    skill_support.use_request(skills, skills.team, 1, 0),
  ])
  assert skill_support.send(skills, request) == forbidden
}

pub fn the_version_in_use_shows_no_draft_test() -> Nil {
  use skills <- skill_support.with_skills
  skill_support.published(
    skills,
    skill_support.mine,
    "1",
    "The published words.",
  )
  let assert #(200, _) =
    skill_support.send(
      skills,
      skill_support.use_request(skills, skill_support.mine, 1, 0),
    )
  let _ = skill_support.draft(skills, skill_support.mine, "2", "Not ready yet.")
  let assert #(200, shown) =
    skill_support.send(
      skills,
      skill_support.call(Get, "/" <> skills.name, skill_support.mine),
    )
  assert string.contains(shown, "The published words.")
  assert !string.contains(shown, "Not ready yet.")
}

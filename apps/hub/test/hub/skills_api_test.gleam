//// What a person may not see or do with a skill through the API.

import gleam/http.{Get}
import gleam/http/request as http_request
import gleam/list
import gleam/string
import hub/skill_support.{
  call, draft, mine, published, save_request, send, step_request, submitted,
  use_request, with_skills,
}

pub fn a_skill_of_another_team_looks_missing_test() {
  use skills <- with_skills
  let theirs = skills.foreign
  let missing = #(404, "{\"error\":\"unknown_skill\"}")
  let path = "/" <> skills.name
  use request <- list.each([
    call(Get, path, theirs),
    call(Get, path <> "/history", theirs),
    call(Get, path <> "/versions/1", theirs),
    save_request(skills, theirs, "2", "Mine now."),
    step_request(skills, theirs, "1", "submit", skills.foreign_sha256),
    use_request(skills, theirs, 1, 1),
  ])
  assert send(skills, request) == missing
}

pub fn a_skill_of_another_team_is_in_no_list_test() {
  use skills <- with_skills
  let search =
    call(Get, "", mine) |> http_request.set_query([#("words", skills.name)])
  let assert #(200, listed) = send(skills, search)
  assert !string.contains(listed, skills.foreign)
}

pub fn a_member_sends_to_review_and_decides_nothing_test() {
  use skills <- with_skills
  let sha256 = submitted(skills, skills.team, "1", "Of the team.")
  let forbidden = #(403, "{\"error\":\"forbidden\"}")
  use request <- list.each([
    step_request(skills, skills.team, "1", "publish", sha256),
    step_request(skills, skills.team, "1", "reject", sha256),
    use_request(skills, skills.team, 1, 0),
  ])
  assert send(skills, request) == forbidden
}

pub fn the_version_in_use_shows_no_draft_test() {
  use skills <- with_skills
  published(skills, mine, "1", "The published words.")
  let assert #(200, _) = send(skills, use_request(skills, mine, 1, 0))
  let _ = draft(skills, mine, "2", "Not ready yet.")
  let assert #(200, shown) = send(skills, call(Get, "/" <> skills.name, mine))
  assert string.contains(shown, "The published words.")
  assert !string.contains(shown, "Not ready yet.")
}

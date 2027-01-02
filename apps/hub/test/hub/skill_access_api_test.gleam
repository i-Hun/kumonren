import gleam/dynamic/decode
import gleam/http.{Get}
import gleam/json
import gleam/list
import gleam/string
import hub/company_people
import hub/skill_support
import hub/support
import skill_hub

pub fn skill_choices_and_existing_grants_identify_even_a_unique_person_test() -> Nil {
  use skills <- skill_support.with_skills
  let database = skills.context.database
  let name = support.fresh("Robin")
  let id = company_people.someone(database, name).id
  let label = name <> " (" <> string.slice(id, 0, 8) <> ")"
  let read = fn(scope) {
    let request =
      skill_support.call(Get, "/" <> skills.name <> "/access", scope)
    let assert #(200, body) = skill_support.send(skills, request)
    let person = {
      use id <- decode.field("id", decode.string)
      use name <- decode.field("name", decode.string)
      decode.success(#(id, name))
    }
    let assert Ok(found) =
      json.parse(body, decode.at(["people"], decode.list(person)))
    found
  }
  let _ = skill_support.draft(skills, skill_support.mine, "1", "My skill.")
  assert list.key_find(read(skill_support.mine), id) == Ok(label)

  // A member cannot grant access, but sees who already has it.
  let _ = skill_support.draft(skills, skills.team, "1", "Our skill.")
  let assert Ok(_) =
    skill_hub.change_access(
      skill_hub.postgres(database),
      scopes: [skills.team],
      scope: skills.team,
      name: skills.name,
      with: "personal/" <> id,
      grant: skill_hub.given,
      seen: 0,
      person: "local",
    )
  assert read(skills.team) == [#(id, label)]
}

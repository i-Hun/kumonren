import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import hub/company_people
import hub/support
import hub/team_board_support.{type World}
import people

const personal = "/api/v1/model-purposes"

pub fn advisor_setting_can_be_enabled_and_cleared_without_backups_test() -> Nil {
  use world <- team_board_support.without_model
  let model = world.context.model
  let assert #(200, _) = change(world, personal, json.string(model), [])
  assert advisor(world, personal)
    == Some(#(Some(model), Some(model), "advisor", False, []))

  let assert #(422, body) =
    change(world, personal, json.null(), [
      #("backups", json.array([model], json.string)),
    ])
  assert support.text_of(body, "error") == "invalid_purpose"
  assert advisor(world, personal)
    == Some(#(Some(model), Some(model), "advisor", False, []))

  let assert #(200, _) = change(world, personal, json.null(), [])
  assert advisor(world, personal) == Some(#(None, None, "none", False, []))
}

pub fn a_team_lead_cannot_read_or_choose_an_advisor_for_the_team_test() -> Nil {
  use world <- team_board_support.without_model
  company_people.lead(
    world.database,
    world.admin,
    world.team,
    people.local_user.id,
  )
  let path = "/api/v1/teams/" <> world.team <> "/model-purposes"
  let assert #(422, body) =
    change(world, path, json.string(world.context.model), [])
  assert support.text_of(body, "error") == "invalid_purpose"
  assert advisor(world, path) == None
}

fn change(
  world: World,
  path: String,
  model: json.Json,
  fields: List(#(String, json.Json)),
) -> #(Int, String) {
  team_board_support.post(world, path, support.fresh("advisor"), [
    #("purpose", json.string("advisor")),
    #("model", model),
    ..fields
  ])
}

fn advisor(
  world: World,
  path: String,
) -> Option(#(Option(String), Option(String), String, Bool, List(String))) {
  let assert #(200, body) = team_board_support.get(world, path)
  let row = {
    use kind <- decode.field("purpose", decode.string)
    use model <- decode.field("model", decode.optional(decode.string))
    use effective <- decode.field(
      "effective_model",
      decode.optional(decode.string),
    )
    use source <- decode.field("source", decode.string)
    use chainable <- decode.field("chainable", decode.bool)
    use backups <- decode.field("backups", decode.list(decode.string))
    decode.success(#(kind, #(model, effective, source, chainable, backups)))
  }
  let assert Ok(rows) =
    json.parse(body, decode.field("purposes", decode.list(row), decode.success))
  list.key_find(rows, "advisor")
  |> option.from_result
}

//// Display identity belongs to a team, not to the immutable scope name.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import rights/domain

pub type Profile {
  Profile(slug: String, name: String, mark: String, may_edit: Bool)
}

pub fn memberships(
  held: List(domain.Held),
  person: String,
  wanted: Option(String),
) -> List(Profile) {
  list.filter_map(held, fn(member) {
    case member.scope {
      domain.Team(slug) if wanted == None || wanted == Some(slug) -> {
        let allowed = domain.allows(person, [member], member.scope, _)
        use Nil <- result.map(allowed(domain.Use))
        Profile(
          slug:,
          name: slug,
          mark: "users",
          may_edit: allowed(domain.Publish) == Ok(Nil),
        )
      }
      domain.Personal(_) | domain.Company | domain.Team(_) ->
        Error(domain.NotFound)
    }
  })
}

pub fn change(
  name: String,
  mark: String,
  slug: String,
) -> Result(Profile, domain.Refusal) {
  let name = string.trim(name)
  let invalid_name =
    name == ""
    || string.length(name) > 80
    || list.any(string.to_utf_codepoints(name), control)
  use <- bool.guard(invalid_name, Error(domain.Invalid("name")))
  case mark {
    "users" | "compass" | "flask-conical" | "layers" | "rocket" | "shield" ->
      Ok(Profile(slug:, name:, mark:, may_edit: True))
    _ -> Error(domain.Invalid("mark"))
  }
}

fn control(codepoint: UtfCodepoint) -> Bool {
  let code = string.utf_codepoint_to_int(codepoint)
  code < 32 || { code >= 127 && code <= 159 } || code == 8232 || code == 8233
}

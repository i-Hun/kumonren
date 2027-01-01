//// Many published skills or agents in one read, for a caller that has to
//// decide about each one of a list. The rules are those of
//// `skill_hub.read_skill`; the number of queries does not grow with the list.

import gleam/dict.{type Dict}
import gleam/list
import gleam/result
import registry
import skill_hub
import skill_hub/domain
import skill_hub/read_skill/handler
import skill_hub/store

/// Skills under the label, keyed by scope and name. One of a scope outside of
/// `own` is read only when it is shared with one of `sharing`. A skill that
/// `skill_hub.read_skill` would not find is not in the dictionary.
pub fn read(
  store: skill_hub.Store,
  own own: List(String),
  sharing sharing: List(String),
  wanted wanted: List(#(String, String)),
  label label: String,
) -> Result(
  Dict(#(String, String), Result(skill_hub.Skill, skill_hub.Refusal)),
  skill_hub.Refusal,
) {
  handler.handle_many(store.database, own:, sharing:, wanted:, label:)
  |> result.map_error(refused)
  |> result.map(
    dict.map_values(_, fn(_, found) {
      case found {
        Error(handler.Unchecked) -> Error(skill_hub.NeverChecked)
        Ok(skill) ->
          Ok(skill_hub.Skill(
            name: skill.card.name,
            description: skill.card.description,
            version: skill.version,
            sha256: skill.sha256,
            files: list.map(skill.files, fn(file) {
              skill_hub.File(file.path, file.text)
            }),
            agent: skill.card.agent,
          ))
      }
    }),
  )
}

fn refused(refusal: store.Refusal) -> skill_hub.Refusal {
  case refusal {
    domain.Refused(refusal) -> skill_hub.Refused(refusal)
    domain.NeverChecked -> skill_hub.NeverChecked
    // A read refuses nothing else.
    domain.CheckFailed(_)
    | domain.Invalid(_)
    | domain.NotFound
    | domain.ProposalIdReused
    | domain.AlreadyDecided
    | domain.AccessChanged
    | domain.TextChanged ->
      skill_hub.Refused(registry.Failed("unexpected refusal of a batch read"))
  }
}

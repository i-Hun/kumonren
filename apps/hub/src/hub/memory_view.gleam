//// A memory record as the public API shows it: its text, where it is from, the
//// name of its author and whether the reader may change it.

import gleam/dict.{type Dict}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/calendar
import gleam/time/timestamp
import hub/context.{type Context}
import memory
import people.{type Person}
import rights

/// Who reads the records, with what is looked up once for all of them.
pub opaque type Reader {
  Reader(person: String, manages: List(String), names: Dict(String, String))
}

/// Why the records cannot be shown.
pub type Unshown {
  NoAnswer
  Broken(detail: String)
}

/// The teams that the person manages and the names of the authors of these
/// records.
pub fn reader(
  context: Context,
  person: Person,
  records: List(memory.Record),
) -> Result(Reader, Unshown) {
  use manages <- result.try(managed(context, person, records))
  // Their own name is known. The local user has no entry in `people`.
  let known =
    dict.from_list([
      #(people.local_user.id, people.local_user.name),
      #(person.id, person.name),
    ])
  let authors =
    records
    |> list.map(fn(record) { record.origin.author })
    |> list.unique
    |> list.filter(fn(author) { !dict.has_key(known, author) })
  use names <- result.map(
    list.try_fold(authors, known, fn(names, author) {
      case people.find_person(context.people, person_id: author) {
        Ok(found) -> Ok(dict.insert(names, author, found.name))
        // They are gone from the installation: the record stays without a name.
        Error(people.UnknownPerson) -> Ok(names)
        Error(people.TryAgain(..)) -> Error(NoAnswer)
        Error(people.NotSignedIn as refusal)
        | Error(people.AttemptRefused as refusal)
        | Error(people.ProviderRefused(_) as refusal)
        | Error(people.PersonDisabled as refusal)
        | Error(people.AwaitingApproval as refusal)
        | Error(people.LocalUser as refusal)
        | Error(people.Failed(_) as refusal) ->
          Error(Broken(string.inspect(refusal)))
      }
    }),
  )
  Reader(person: person.id, manages:, names:)
}

/// A record of a list of one place.
pub fn listed(reader: Reader, record: memory.Record) -> Json {
  json.object(fields(reader, record))
}

/// A found record also says where it is from: its team, or none for an own one.
pub fn found(reader: Reader, record: memory.Record) -> Json {
  let team = case record.owner {
    memory.Personal(..) -> None
    memory.Team(name:) -> Some(name)
  }
  json.object(
    list.append(fields(reader, record), [
      #("team", json.nullable(team, json.string)),
    ]),
  )
}

/// Only a team record asks for a role.
fn managed(
  context: Context,
  person: Person,
  records: List(memory.Record),
) -> Result(List(String), Unshown) {
  let of_team =
    list.any(records, fn(record) {
      case record.owner {
        memory.Team(..) -> True
        memory.Personal(..) -> False
      }
    })
  case of_team {
    False -> Ok([])
    True ->
      case
        rights.management(rights.postgres(context.database), person: person.id)
      {
        Ok(management) -> Ok(management.teams)
        Error(rights.TryAgain) -> Error(NoAnswer)
        Error(rights.NotFound as refusal)
        | Error(rights.Denied as refusal)
        | Error(rights.Invalid(_) as refusal)
        | Error(rights.TeamExists as refusal)
        | Error(rights.RoleChanged as refusal)
        | Error(rights.LastAdministrator as refusal)
        | Error(rights.AdministratorExists as refusal)
        | Error(rights.Failed(_) as refusal) ->
          Error(Broken(string.inspect(refusal)))
      }
  }
}

fn fields(reader: Reader, record: memory.Record) -> List(#(String, Json)) {
  let origin = case record.origin {
    memory.Written(author:) -> [
      #("author", json.string(author)),
      #("kind", json.string("person")),
    ]
    memory.Shared(author:, source_id:) -> [
      #("author", json.string(author)),
      #("kind", json.string("shared")),
      #("source_id", json.string(source_id)),
    ]
    memory.ByAgent(author:, turn_id:) -> [
      #("author", json.string(author)),
      #("kind", json.string("agent")),
      #("turn_id", json.string(turn_id)),
    ]
  }
  let time = fn(at) {
    json.string(timestamp.to_rfc3339(at, calendar.utc_offset))
  }
  let name: Option(String) =
    dict.get(reader.names, record.origin.author) |> option.from_result
  [
    #("id", json.string(record.record_id)),
    #("text", json.string(record.text)),
    #("origin", json.object(origin)),
    #("author_name", json.nullable(name, json.string)),
    #(
      "may_change",
      json.bool(memory.may_change(
        record,
        person: reader.person,
        manages: reader.manages,
      )),
    ),
    #("created_at", time(record.created_at)),
    #("updated_at", time(record.updated_at)),
    ..case record.owner, record.agent {
      memory.Personal(person), Some(agent) -> [
        #("agent", json.string("person/" <> person <> "/" <> agent)),
      ]
      memory.Personal(_), None | memory.Team(_), _ -> []
    }
  ]
}

//// The owner's undo of an agent's first release. Archiving leaves the
//// immutable skill and its history available to the existing restore path.

import audit
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/option.{None, Some}
import gleam/result
import hub/context.{type Context}
import hub/reply
import hub/skill_agent_history
import hub/skill_replies
import hub/skills.{type Address, type Stop}
import people.{type Person}
import registry
import rights
import skill_curator
import skill_hub
import storage
import wisp.{type Request, type Response}

pub fn put(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use skill, _ <- skill_replies.addressed(request, values)
  use <- bool.guard(
    skill.scope != "personal/" <> person.id,
    reply.problem("forbidden", 403),
  )
  let wanted = {
    use version <- decode.field("version", decode.int)
    use moves <- decode.field("moves", decode.int)
    use resource <- decode.field("resource_id", decode.string)
    use revision <- decode.field("archive_revision", decode.int)
    decode.success(#(version, moves, resource, revision))
  }
  use #(version, moves, resource, revision) <- skill_replies.body(
    request,
    wanted,
  )
  use <- bool.guard(version < 1, skill_replies.invalid("version"))
  use <- bool.guard(moves < 1, skill_replies.invalid("moves"))
  use <- bool.guard(revision < 0, skill_replies.invalid("archive_revision"))
  skill_replies.written(archive(
    context,
    person,
    skill,
    version,
    moves,
    resource,
    revision,
  ))
}

fn archive(
  context: Context,
  person: Person,
  skill: Address,
  version: Int,
  moves: Int,
  resource: String,
  revision: Int,
) -> Result(registry.Outcome, Stop) {
  use Nil <- result.try(skills.may(
    context,
    person.id,
    rights.Publish,
    skill.scope,
  ))
  use tx <- storage.transaction(context.database, failed)
  use history <- result.try(
    registry.locked_history(
      tx,
      scopes: [skill.scope],
      record: registry.Record(skill.scope, registry.Skill, skill.name),
    )
    |> result.map_error(registry_stop),
  )
  use <- bool.guard(
    skills.moves(history) != moves
      || skill_agent_history.creation_version(history) != Some(version),
    Error(registry_stop(registry.LabelMoved)),
  )
  use genuine <- result.try(skill_agent_history.was_created(
    tx,
    person.id,
    skill,
    version,
    resource,
  ))
  use <- bool.guard(!genuine, Error(registry_stop(registry.LabelMoved)))
  use changed <- result.try(
    skill_curator.archive_if_revision(
      tx,
      skill.scope,
      skill.name,
      archived: True,
      revision:,
      run: None,
      by: person.id,
    )
    |> result.map_error(failed),
  )
  use <- bool.guard(changed == None, Error(registry_stop(registry.LabelMoved)))
  use <- bool.guard(changed == Some(False), Ok(registry.Repeated))
  use Nil <- result.map(
    audit.record_action(
      tx,
      audit.Action(
        actor: audit.Person(person.id),
        on_behalf_of: None,
        name: "skill.creation_archived",
        target: skill_agent_history.target(resource),
        outcome: audit.Done,
        facts: dict.from_list([
          #("version", audit.Number(version)),
          #("moves", audit.Number(moves)),
        ]),
      ),
    )
    |> result.map_error(failed),
  )
  registry.Done
}

fn registry_stop(refusal: registry.Refusal) -> Stop {
  skills.Skill(skill_hub.Refused(refusal))
}

fn failed(failure: storage.Failure) -> Stop {
  let refusal = case failure {
    storage.Unavailable -> registry.TryAgain
    storage.Constraint(name:) ->
      registry.Failed("skill archive constraint: " <> name)
    storage.Defect(detail:) -> registry.Failed(detail)
  }
  registry_stop(refusal)
}

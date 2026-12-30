import delegation
import gleam/erlang/process
import gleam/option.{None, Some}
import gleam/result
import hub/agent_support
import hub/consultation
import hub/consultation_fence
import hub/delegation_support as split
import hub/key_support
import hub/support
import hub/team_board_support as board
import hub/turn_access
import identity
import rights
import storage
import task_models
import wisp

pub fn answering_does_not_publish_a_pending_consultation_after_membership_is_revoked_test() -> Nil {
  use world, hop, answer, receipt <- pending
  board.leave(world, hop.person)
  let publication = answer()
  assert #(publication, receipt()) == #(False, Ok(delegation.Pending))
}

pub fn pending_answer_does_not_pass_a_membership_revocation_in_flight_test() -> Nil {
  use world, hop, answer, receipt <- pending
  let publication = during_revocation(world, hop.person, answer)
  assert #(publication, receipt()) == #(False, Ok(delegation.Pending))
}

pub fn cached_answer_does_not_pass_a_membership_revocation_in_flight_test() -> Nil {
  use world, hop, answer, receipt <- pending
  assert answer()
  assert answer()
  let publication = during_revocation(world, hop.person, answer)
  assert #(publication, receipt()) == #(False, Ok(delegation.Answered))
}

fn during_revocation(
  world: board.World,
  member: String,
  answer: fn() -> Bool,
) -> Bool {
  use writer <- support.with_database
  let revoked = {
    use tx <- storage.transaction(writer, fn(_) { rights.TryAgain })
    use _ <- result.try(rights.change_role(
      rights.in_transaction(tx),
      scope: "team/" <> world.team,
      member:,
      role: None,
      seen: 1,
      person: world.admin,
    ))
    // The normal revocation is written but uncommitted on its own connection.
    // Answering on the pool must not publish against the old snapshot.
    Ok(answer())
  }
  let assert Ok(status) = revoked
  status
}

fn pending(
  run: fn(
    board.World,
    consultation.Hop,
    fn() -> Bool,
    fn() -> Result(delegation.Consultation, storage.Failure),
  ) -> Nil,
) -> Nil {
  use world <- board.without_model
  let context = world.context
  let scope = "team/" <> world.team
  let agent = scope <> "/checker"
  agent_support.publish(
    world.database,
    scope,
    "checker",
    1,
    "",
    "Check arithmetic.",
  )
  let turn =
    key_support.asked(
      context,
      key_support.key(context, world.bo.id),
      support.fresh("stale-hop"),
    )
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      turn.token,
      turn.id,
    )
  let assert Ok(authority) = turn_access.authority(context, grant)
  let assert Ok(hop) =
    consultation.begin(context, grant, turn.token, authority.right, agent)
  let assert Ok(_) =
    task_models.configure_purpose(
      world.database,
      "person/" <> hop.person,
      "advisor",
      Some(context.model),
      support.fresh("choose"),
    )
  let id = delegation.consultation_id(turn.id, "advisor-check")
  let digest = "advisor-question"
  let denied = "not asked: agent unavailable"
  let assert Ok(#(_, selected)) =
    consultation.route(context, context, hop, id, consultation.Advisor)
  let accepted =
    consultation_fence.run(
      context,
      hop,
      id,
      digest,
      selected,
      consultation_fence.Asking,
      denied,
      fn() { wisp.response(204) },
    )
  assert accepted.status == 204
  assert delegation.consultation(world.database, turn.id, id, digest)
    == Ok(delegation.Pending)

  let answer = fn() {
    let published = process.new_subject()
    let _ =
      consultation_fence.run(
        context,
        hop,
        id,
        digest,
        selected,
        consultation_fence.Answering,
        denied,
        fn() {
          process.send(published, Nil)
          wisp.response(204)
        },
      )
    process.receive(published, 0) == Ok(Nil)
  }
  let receipt = fn() {
    delegation.consultation(world.database, turn.id, id, digest)
  }
  run(world, hop, answer, receipt)
  split.finish(context, turn, "Done")
}

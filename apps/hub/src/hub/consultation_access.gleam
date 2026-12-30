//// Hold the parts of live consultation access that other writers can change.

import agent_fence
import api_keys
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/access
import hub/context.{type Context}
import hub/paying_session
import hub/skills.{type Address}
import hub/written_agent
import identity
import people
import pog
import registry
import rights
import skill_curator

/// The consultation already holds the target and claim. Do not wait for the
/// remaining locks: disable takes person/key before company, restore takes
/// company before people and agents, and branches hold the session first.
pub fn hold(
  context: Context,
  tx: pog.Connection,
  parent: identity.Grant,
  person: String,
  target: Address,
) -> Bool {
  let key = fn() {
    use session <- result.try(paying_session.of(tx, parent.session_id))
    api_keys.try_hold_payer(tx, session)
  }
  {
    access.is_local(person)
    || result.is_ok(api_keys.key_of_principal(person))
    || people.try_hold_person(tx, person) == Ok(True)
  }
  && key() == Ok(Nil)
  && rights.try_hold_roles(tx) == Ok(True)
  && publication(tx, target)
  && case parent.written_agent {
    None -> True
    Some(named) -> {
      let caller = {
        use #(name, _) <- result.try(string.split_once(named, ":"))
        written_agent.address(context, name) |> result.replace_error(Nil)
      }
      case caller {
        Ok(address) ->
          agent_fence.try_hold(tx, address.scope, address.name) == Ok(True)
          && publication(tx, address)
        Error(_) -> False
      }
    }
  }
}

fn publication(tx: pog.Connection, address: Address) -> Bool {
  registry.try_hold_record(
    tx,
    registry.Record(address.scope, registry.Skill, address.name),
  )
  == Ok(True)
  && skill_curator.try_hold_archive(tx, address.scope, address.name) == Ok(True)
}

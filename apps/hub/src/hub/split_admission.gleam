//// Final authority for a new split, while the settings and ancestry are held.

import autonomy_store
import delegation.{type Work}
import gleam/bool
import gleam/list
import gleam/option
import gleam/result
import hub/context.{type Context}
import hub/executor_access
import hub/executor_authority
import hub/split_rights.{type Lead, type Stop}
import identity
import pog
import usage

pub type Failure {
  Authority(executor_access.Failure)
  PartDenied(Work, Stop)
}

pub fn check(
  tx: pog.Connection,
  context: Context,
  grant: identity.Grant,
  initial: Lead,
  works: List(Work),
) -> Result(Nil, Failure) {
  let person = initial.right.person
  use limit <- result.try(
    autonomy_store.lock_delegation_depth(tx, person)
    |> result.map_error(fn(reason) { Authority(executor_access.failed(reason)) }),
  )
  let version = option.unwrap(grant.written_agent, "")
  let targets =
    list.map(works, fn(work) { split_rights.address(work.agent, version) })
  use context <- result.try(
    executor_authority.admit(tx, context, grant, person, targets)
    |> result.map_error(Authority),
  )
  use lead <- result.try(
    split_rights.lead(context, grant)
    |> result.map_error(fn(stop) {
      case stop {
        split_rights.Refused(_) -> Authority(executor_access.Denied)
        split_rights.Unknown -> Authority(executor_access.Unavailable)
      }
    }),
  )
  use <- bool.guard(
    lead.right.person != person || lead.team != initial.team,
    Error(Authority(executor_access.Denied)),
  )
  use <- bool.guard(
    lead.depth >= limit,
    Error(
      Authority(executor_access.Refused("the delegation depth limit changed")),
    ),
  )
  use _ <- result.try(
    split_rights.available(tx, works, version) |> result.map_error(part_error),
  )
  use _ <- result.try(
    agents(context, lead, works) |> result.map_error(part_error),
  )
  use _ <- result.try(
    usage.lock_turn(tx, lead.root)
    |> result.map_error(fn(reason) { Authority(executor_access.failed(reason)) }),
  )
  executor_access.claim(tx, grant) |> result.map_error(Authority)
}

pub fn agents(
  context: Context,
  lead: Lead,
  works: List(Work),
) -> Result(Nil, #(Work, Stop)) {
  use work <- list.try_each(works)
  use <- bool.guard(work.agent == "", Ok(Nil))
  split_rights.check(context, lead.right, lead.agent, lead.address, work.agent)
  |> result.replace(Nil)
  |> result.map_error(fn(stop) { #(work, stop) })
}

fn part_error(pair: #(Work, Stop)) -> Failure {
  PartDenied(pair.0, pair.1)
}

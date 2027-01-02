//// The keys of programs in the public API: who sees them, changes
//// their limit and ends them. A person has their own. Whoever manages a team
//// sees and ends its keys, and an administrator those of everybody. An auditor
//// only sees those. `new_key_api` makes them.

import api_keys.{type Listed}
import audit
import gleam/bool
import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/api_caller
import hub/context.{type Context}
import hub/key_answers
import hub/money_wait
import hub/person_answers
import hub/reply
import people.{type Person}
import people_background as away
import pog
import rights
import sign_in_providers
import storage
import usage
import webhooks
import wisp.{type Request, type Response}

pub fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let answer = {
    use away <- result.try(works_while_away(context, person))
    use management <- result.try(management(context.database, person))
    use shown <- result.try(visible(context.database, person, management))
    use reviewed <- result.try(reviewed(context.database, person, shown))
    let all = list.append(shown, reviewed)
    let accounts = list.map(all, fn(listed) { api_keys.account(listed.key.id) })
    use used <- result.try(
      usage.used(context.database, accounts, context.period)
      |> result.map_error(key_answers.not_stored),
    )
    let #(own, managed) =
      list.partition(shown, fn(listed) { is_own(listed.key, person) })
    use names <- result.map(names(
      context,
      person,
      list.append(managed, reviewed),
    ))
    let keys = json.array(_, view(_, used, names))
    reply.ok(
      [
        #("works_while_away", json.bool(away)),
        #("keys", keys(own)),
        #(
          "makes_team_keys",
          json.bool(management.team_creation == rights.Permitted),
        ),
        #("managed", keys(managed)),
        #("reviewed", keys(reviewed)),
      ],
      200,
    )
  }
  key_answers.either(answer)
}

/// Without this permission a program or a trigger works only while the person is
/// signed in or was a moment ago.
pub fn works_while_away(
  context: Context,
  person: Person,
) -> Result(Bool, Response) {
  let alone = context.company == None || person.id == people.local_user.id
  use <- bool.guard(alone, Ok(True))
  usable_grant(context, person)
  |> result.map(fn(grant) { grant == people.Given })
  |> result.map_error(not_known(_, context))
}

/// The grant as the person sees it, with the provider that vouches for them.
pub fn usable_grant(
  context: Context,
  person: Person,
) -> Result(people.Grant, people.Refusal) {
  use provider <- result.try(case context.company {
    Some(first) -> sign_in_providers.of_issuer(first, person.issuer)
    None -> Ok(None)
  })
  away.usable_grant(context.people, provider, person.id)
}

fn visible(
  database: pog.Connection,
  person: Person,
  management: rights.Management,
) -> Result(List(Listed), Response) {
  case management.team_creation {
    rights.Permitted -> api_keys.of_everybody(database)
    rights.NotPermitted -> {
      let teams = list.map(management.teams, api_keys.Team)
      api_keys.of_owners(database, [api_keys.Person(person.id), ..teams])
    }
  }
  |> result.map_error(key_answers.trouble)
}

/// The keys that an auditor sees beside those that the person manages.
fn reviewed(
  database: pog.Connection,
  person: Person,
  shown: List(Listed),
) -> Result(List(Listed), Response) {
  use review <- result.try(
    rights.review(rights.postgres(database), person: person.id)
    |> result.map_error(person_answers.refused),
  )
  use <- bool.guard(!review.company, Ok([]))
  api_keys.of_everybody(database)
  |> result.map(list.filter(_, fn(listed) { !list.contains(shown, listed) }))
  |> result.map_error(key_answers.trouble)
}

/// What the owners are called. Only an administrator and an auditor see keys of
/// other people.
fn names(
  context: Context,
  person: Person,
  managed: List(Listed),
) -> Result(Dict(String, String), Response) {
  let of_people =
    list.any(managed, fn(listed) {
      case listed.key.owner {
        api_keys.Person(_) -> True
        api_keys.Team(_) -> False
      }
    })
  use <- bool.guard(!of_people, Ok(dict.from_list([#(person.id, person.name)])))
  people.everybody(context.people)
  |> result.map(fn(everybody) {
    list.map(everybody, fn(one) { #(one.person.id, one.person.name) })
    |> dict.from_list
  })
  |> result.map_error(not_known(_, context))
}

/// Changes the limit of a key: the person of their own, an administrator that of
/// a team. What it has spent already still counts.
pub fn change(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use id <- only(values)
  use limit <- key_answers.body(request, decode.at(["limit_micro"], decode.int))
  use <- key_answers.valid(key_answers.is_limit(limit), "invalid_limit")
  let changed = {
    use transaction <- storage.transaction(
      context.database,
      on_failure: key_answers.not_stored,
    )
    use Nil <- result.try(may_change(transaction, person, id))
    key_answers.set_limit(transaction, context, person, id, "key.limit", limit)
  }
  case changed {
    Error(response) -> response
    Ok(Nil) -> {
      money_wait.limit_changed(context.database)
      wisp.no_content()
    }
  }
}

/// An error unless this person may change the limit and the notifications of a
/// key: the person of their own, an administrator those of a team. Nobody
/// changes a revoked one.
pub fn may_change(
  database: pog.Connection,
  person: Person,
  id: String,
) -> Result(Nil, Response) {
  use #(key, state) <- result.try(find(database, id))
  use may <- result.try(case key.owner {
    api_keys.Person(_) -> Ok(is_own(key, person))
    api_keys.Team(_) ->
      management(database, person)
      |> result.map(fn(management) {
        management.team_creation == rights.Permitted
      })
  })
  case may && state != api_keys.Revoked {
    True -> Ok(Nil)
    False -> Error(unknown_key())
  }
}

/// A repeat changes nothing.
pub fn revoke(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  use id <- only(values)
  let revoked = {
    use transaction <- storage.transaction(
      context.database,
      on_failure: key_answers.not_stored,
    )
    use #(key, _) <- result.try(find(transaction, id))
    use may <- result.try(may_revoke(transaction, person, key))
    use <- bool.guard(!may, Error(unknown_key()))
    use revoked <- result.try(
      api_keys.revoke(transaction, key_id: id)
      |> result.map_error(key_answers.trouble),
    )
    case revoked {
      None -> Error(unknown_key())
      Some(api_keys.RevokedBefore) -> Ok(wisp.no_content())
      Some(api_keys.RevokedNow) -> {
        use Nil <- result.try(
          webhooks.turn_off(transaction, owner: id)
          |> result.map_error(key_answers.not_stored),
        )
        key_answers.action(person, id, "key.revoked")
        |> audit.record_action(transaction, _)
        |> result.replace(wisp.no_content())
        |> result.map_error(key_answers.not_stored)
      }
    }
  }
  key_answers.either(revoked)
}

fn may_revoke(
  database: pog.Connection,
  person: Person,
  key: api_keys.Key,
) -> Result(Bool, Response) {
  use <- bool.guard(is_own(key, person), Ok(True))
  use management <- result.map(management(database, person))
  management.team_creation == rights.Permitted
  || case key.owner {
    api_keys.Person(_) -> False
    api_keys.Team(name:) -> list.contains(management.teams, name)
  }
}

fn is_own(key: api_keys.Key, person: Person) -> Bool {
  key.owner == api_keys.Person(person.id)
}

fn management(
  database: pog.Connection,
  person: Person,
) -> Result(rights.Management, Response) {
  rights.management(rights.postgres(database), person: person.id)
  |> result.map_error(person_answers.refused)
}

pub fn find(
  database: pog.Connection,
  id: String,
) -> Result(#(api_keys.Key, api_keys.State), Response) {
  use found <- result.try(
    api_keys.find(database, key_id: id) |> result.map_error(key_answers.trouble),
  )
  option.to_result(found, unknown_key())
}

fn view(
  listed: Listed,
  used: List(#(String, Int, Int)),
  names: Dict(String, String),
) -> Json {
  let account = api_keys.account(listed.key.id)
  let money: Option(#(String, Int, Int)) =
    list.find(used, fn(row) { row.0 == account })
    |> option.from_result
  let #(owner, owner_name) = case listed.key.owner {
    api_keys.Person(id:) -> #(
      "person/" <> id,
      dict.get(names, id) |> result.unwrap(id),
    )
    api_keys.Team(name:) -> #("team/" <> name, name)
  }
  let state = case listed.state {
    api_keys.Works -> "works"
    api_keys.Expired -> "expired"
    // Such a key is not in the list.
    api_keys.Revoked -> "revoked"
  }
  let time = key_answers.time
  json.object([
    #("id", json.string(listed.key.id)),
    #("name", json.string(listed.key.name)),
    #("owner", json.string(owner)),
    #("owner_name", json.string(owner_name)),
    #("team", json.nullable(listed.key.team, json.string)),
    #("agent", json.nullable(listed.key.agent, json.string)),
    #("created_at", time(listed.created_at)),
    #("expires_at", time(listed.expires_at)),
    #("used_at", json.nullable(listed.used_at, time)),
    #("state", json.string(state)),
    #("limit_micro", json.nullable(money, fn(row) { json.int(row.1) })),
    #("used_micro", json.nullable(money, fn(row) { json.int(row.2) })),
  ])
}

/// Goes on with the one value of the address.
pub fn only(values: List(String), next: fn(String) -> Response) -> Response {
  case values {
    [id] -> next(id)
    _ -> wisp.not_found()
  }
}

/// The answer for a key that is not there or not for this person.
pub fn unknown_key() -> Response {
  reply.problem("unknown_key", 404)
}

fn not_known(refusal: people.Refusal, context: Context) -> Response {
  api_caller.answer(api_caller.refused(refusal, context, "api"))
}

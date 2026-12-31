//// An administrator adds, changes and removes the providers of sign-in beside the
//// one of the environment. A client secret goes in and never comes out.

import audit
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/directory_change
import hub/reply
import hub/sign_in_answer.{
  type Stop, Changed, Directory, Invalid, IssuerTaken, KeyClosed, NameTaken,
  Store, Unknown,
}
import hub/stored_providers
import people.{type Person}
import pog
import sign_in_providers.{type Stored}
import storage
import wisp.{type Request, type Response}

const provider_action = "sign_in.provider.changed"

type Wanted {
  Wanted(
    stored: Stored,
    /// None keeps the stored secret.
    client_secret: Option(String),
    /// The revision that was read, or none for a new provider.
    revision: Option(Int),
  )
}

fn provider_decoder(name: String) -> Decoder(Wanted) {
  let text = fn(field, next) {
    decode.optional_field(field, "", decode.string, fn(value) {
      next(string.trim(value))
    })
  }
  use label <- text("label")
  use issuer <- text("issuer")
  use client_id <- text("client_id")
  use client_secret <- decode.optional_field(
    "client_secret",
    None,
    decode.optional(decode.string),
  )
  use scopes <- text("scopes")
  use params <- text("params")
  use required_claim <- text("required_claim")
  use admits_everybody <- decode.field("admits_everybody", decode.bool)
  use enabled <- decode.field("enabled", decode.bool)
  use revision <- decode.field("revision", decode.optional(decode.int))
  let stored =
    sign_in_providers.stored(
      name,
      label,
      issuer,
      client_id,
      <<>>,
      scopes,
      params,
      required_claim,
      admits_everybody,
      enabled,
      option.unwrap(revision, 0),
    )
  decode.success(Wanted(stored:, client_secret:, revision:))
}

pub fn save(
  request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  let name = string.concat(values)
  use wanted <- sign_in_answer.body(request, provider_decoder(name))
  let Wanted(stored:, client_secret:, revision:) = wanted
  sign_in_answer.either({
    use first <- result.try(sign_in_answer.allowed(
      context,
      person,
      provider_action,
    ))
    let taken =
      stored.issuer == sign_in_providers.issuer(first) && stored.enabled
    use <- bool.guard(!sign_in_providers.is_name(name), Error(Invalid("name")))
    use <- bool.guard(
      stored.label == "" || string.length(stored.label) > 60,
      Error(Invalid("label")),
    )
    use <- bool.guard(taken, Error(Invalid("issuer")))
    use ready <- result.try(sealed(context, stored, client_secret, revision))
    let action = case revision {
      None -> "sign_in.provider.added"
      Some(_) -> provider_action
    }
    use transaction <- storage.transaction(context.database, Store)
    use saved <- result.try(
      sign_in_providers.save(transaction, ready, revision:)
      |> result.map_error(Store),
    )
    use saved <- result.try(case saved, revision {
      Some(saved), _ -> Ok(saved)
      None, Some(_) -> Error(Changed)
      None, None -> Error(taken_by(transaction, name))
    })
    use Nil <- result.try(case ready.enabled {
      True -> Ok(Nil)
      False -> sign_out(transaction, first, person, ready)
    })
    sign_in_answer.noted(person, action, "sign-in-provider/" <> name, [
      #("enabled", yes(ready.enabled)),
      #("admits_everybody", yes(ready.admits_everybody)),
      #("new_secret", yes(option.is_some(client_secret))),
    ])
    |> audit.record_action(transaction, _)
    |> result.replace(reply.ok([#("revision", json.int(saved))], 200))
    |> result.map_error(Store)
  })
}

/// Why a provider could not be added.
fn taken_by(transaction: pog.Connection, name: String) -> Stop {
  case sign_in_providers.all(transaction) {
    Ok(all) ->
      case list.any(all, fn(one) { one.name == name }) {
        True -> NameTaken
        False -> IssuerTaken
      }
    Error(failure) -> Store(failure)
  }
}

/// Checked like the provider of the environment. A stored secret stays with its
/// issuer.
fn sealed(
  context: Context,
  stored: Stored,
  client_secret: Option(String),
  revision: Option(Int),
) -> Result(Stored, Stop) {
  let get = context.installation.setting
  use vault <- result.try(served(stored_providers.vault(get)))
  use #(ready, secret) <- result.try(case client_secret {
    Some(secret) ->
      served(stored_providers.seal(vault, stored, secret))
      |> result.map(fn(ready) { #(ready, secret) })
    None -> {
      use all <- result.try(
        sign_in_providers.all(context.database) |> result.map_error(Store),
      )
      use kept <- result.try(
        list.find(all, fn(one) {
          one.name == stored.name && Some(one.revision) == revision
        })
        |> result.replace_error(case revision {
          None -> Invalid("client_secret")
          Some(_) -> Changed
        }),
      )
      use <- bool.guard(kept.issuer != stored.issuer, Error(Invalid("issuer")))
      use secret <- result.map(served(stored_providers.open(vault, kept)))
      #(sign_in_providers.with_secret(stored, kept.sealed_secret), secret)
    }
  })
  served(stored_providers.read(get, stored, secret)) |> result.replace(ready)
}

fn served(
  answer: Result(value, stored_providers.NotServed),
) -> Result(value, Stop) {
  use reason <- result.map_error(answer)
  case reason {
    stored_providers.KeyClosed -> KeyClosed
    stored_providers.Unusable(field:) -> Invalid(field)
  }
}

/// Whoever turns a provider off or removes it signs out its people. Not
/// themselves: another way in has to work for that.
fn sign_out(
  transaction: pog.Connection,
  first: people.Provider,
  person: Person,
  stored: Stored,
) -> Result(Nil, Stop) {
  use <- bool.guard(stored.issuer == sign_in_providers.issuer(first), Ok(Nil))
  use <- bool.guard(
    stored.issuer == person.issuer,
    Error(Directory(directory_change.ShutsYouOut)),
  )
  sign_in_providers.sign_out(transaction, stored.issuer)
  |> result.map_error(Store)
}

pub fn remove(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  let name = string.concat(values)
  let action = "sign_in.provider.removed"
  sign_in_answer.either({
    use first <- result.try(sign_in_answer.allowed(context, person, action))
    use transaction <- storage.transaction(context.database, Store)
    use all <- result.try(
      sign_in_providers.all(transaction) |> result.map_error(Store),
    )
    use stored <- result.try(
      list.find(all, fn(one) { one.name == name })
      |> result.replace_error(Unknown),
    )
    use found <- result.try(
      sign_in_providers.remove(transaction, name) |> result.map_error(Store),
    )
    use <- bool.guard(!found, Error(Unknown))
    use Nil <- result.try(sign_out(transaction, first, person, stored))
    sign_in_answer.noted(person, action, "sign-in-provider/" <> name, [])
    |> audit.record_action(transaction, _)
    |> result.replace(wisp.response(204))
    |> result.map_error(Store)
  })
}

fn yes(value: Bool) -> audit.Fact {
  audit.Code(case value {
    True -> "yes"
    False -> "no"
  })
}

//// What the operations on the sign-in of a company share: who may do them, the
//// entry in the action log and the answer to each refusal.

import audit
import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/option.{None}
import gleam/result
import hub/context.{type Context}
import hub/directory_change
import hub/mcp_servers_api
import hub/record
import hub/reply
import people.{type Person}
import rights
import storage
import wisp.{type Request, type Response}

pub type Stop {
  Refused(mcp_servers_api.Stop)
  /// People sign in with the token of the hub, so there is nobody to add.
  NoCompany
  /// Somebody else added, changed or removed it meanwhile.
  Changed
  /// Another provider has this name or issuer.
  NameTaken
  IssuerTaken
  Unknown
  Invalid(field: String)
  KeyClosed
  Directory(directory_change.Stop)
  Store(storage.Failure)
}

/// The provider of the environment, for an administrator of a company.
pub fn allowed(
  context: Context,
  person: Person,
  action: String,
) -> Result(people.Provider, Stop) {
  use Nil <- result.try(
    mcp_servers_api.allow(context, person, action, fn(store, person) {
      rights.require_administrator(store, person:)
    })
    |> result.map_error(Refused),
  )
  option.to_result(context.company, NoCompany)
}

/// Never an address, a client or a key.
pub fn noted(
  person: Person,
  action: String,
  target: String,
  facts: List(#(String, audit.Fact)),
) -> audit.Action {
  let by = audit.Person(person.id)
  audit.Action(
    ..record.action(by, None, action, target, audit.Done),
    facts: dict.from_list(facts),
  )
}

pub fn body(
  request: Request,
  decoder: Decoder(value),
  next: fn(value) -> Response,
) -> Response {
  use body <- wisp.require_json(request)
  case decode.run(body, decoder) {
    Ok(value) -> next(value)
    Error(_) -> reply.problem("invalid_body", 422)
  }
}

fn invalid(field: String) -> Response {
  let fields = [
    #("error", json.string("invalid")),
    #("field", json.string(field)),
  ]
  reply.ok(fields, 422)
}

pub fn either(answer: Result(Response, Stop)) -> Response {
  case answer {
    Ok(response) -> response
    Error(Refused(stop)) -> mcp_servers_api.refuse(stop)
    Error(NoCompany) -> reply.problem("no_company_sign_in", 409)
    Error(Changed) | Error(Directory(directory_change.Changed)) ->
      reply.problem("sign_in_settings_changed", 409)
    Error(NameTaken) -> reply.problem("sign_in_name_taken", 409)
    Error(IssuerTaken) -> reply.problem("sign_in_issuer_taken", 409)
    Error(Unknown) -> reply.problem("unknown_sign_in_setting", 404)
    Error(Invalid(field:)) -> invalid(field)
    Error(Directory(directory_change.Invalid(field:))) -> invalid(field)
    Error(KeyClosed) -> reply.problem("key_closed", 409)
    Error(Directory(directory_change.ShutsYouOut)) ->
      reply.problem("shuts_you_out", 409)
    Error(Directory(directory_change.TryAgain))
    | Error(Store(storage.Unavailable)) -> reply.problem("try_again", 503)
    Error(Directory(directory_change.Failed(detail:)))
    | Error(Store(storage.Constraint(detail)))
    | Error(Store(storage.Defect(detail))) ->
      reply.defect("sign-in settings: " <> detail)
  }
}

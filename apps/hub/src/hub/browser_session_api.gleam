//// The session of a browser in the public API: how a person signs in here, the
//// sign-in of the local user, who is signed in, and the end of the session.

import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result
import hub/api_caller.{type Caller}
import hub/context.{type Context}
import hub/cookies
import hub/emergency
import hub/person_answers
import hub/record
import hub/reply
import hub/setup/api as setup_api
import hub/setup/status as setup_status
import hub/setup/updates
import hub/sign_in
import people.{type Person}
import person_sessions
import rights
import wisp.{type Request, type Response}

const target = "api"

/// How a person signs in at this installation. It needs no sign-in.
pub fn ways(_request: Request, context: Context) -> Response {
  let fields = case context.company {
    None -> [#("kind", json.string("token"))]
    Some(_) -> [
      #("kind", json.string("company")),
      #("path", json.string(sign_in.app_path)),
      #("terminal_path", json.string(sign_in.terminal_path)),
    ]
  }
  reply.ok(fields, 200)
}

/// The local user signs in with their token, at the hub of a company only while
/// the emergency account is on. No form key is needed: a page of
/// another site knows no token, and it cannot send this content type without a
/// permission that the hub never gives.
pub fn sign_in(request: Request, context: Context) -> Response {
  let open = case context.company {
    None -> Ok(True)
    Some(_) -> emergency.is_on(context)
  }
  use open <- on_success(context, open)
  use <- bool.lazy_guard(!open, fn() { reply.problem("company_sign_in", 409) })
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at(["token"], decode.string)) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(token) ->
      case
        crypto.secure_compare(<<token:utf8>>, <<context.access_token:utf8>>)
      {
        True -> start(request, context)
        False -> {
          record.refused(context, "sign_in", "sign_in/local")
          reply.problem("unauthorized", 401)
        }
      }
  }
}

fn start(request: Request, context: Context) -> Response {
  // The grant is read first: a session that is still being made when it ends
  // belongs to it and to no later one.
  use grant <- on_success(context, case context.company {
    None -> Ok(None)
    Some(_) -> emergency.granted(context)
  })
  use signed <- on_success(context, people.sign_in_local(context.people))
  use <- bound(context, signed.cookie, grant)
  reply.ok(
    [
      #("person", person_json(signed.person)),
      #("form_key", json.string(people.form_key(signed.cookie))),
    ],
    200,
  )
  |> case context.company {
    None -> cookies.keep_session(_, request, context, signed.cookie)
    Some(_) -> cookies.keep_emergency(_, request, context, signed.cookie)
  }
}

fn bound(
  context: Context,
  cookie: String,
  grant: Option(Int),
  next: fn() -> Response,
) -> Response {
  case grant {
    None -> next()
    Some(grant) ->
      case person_sessions.bind(context.database, cookie:, grant:) {
        Ok(Nil) -> next()
        Error(failure) -> {
          wisp.log_error("session not bound: " <> failure.detail)
          reply.problem("try_again", 503)
        }
      }
  }
}

fn on_success(
  context: Context,
  answer: Result(a, people.Refusal),
  next: fn(a) -> Response,
) -> Response {
  case answer {
    Ok(value) -> next(value)
    Error(refusal) ->
      api_caller.refused(refusal, context, target) |> api_caller.answer
  }
}

/// The person, whether they administer or audit the company, and the form key for
/// their next request. Whoever comes with the token needs no form key.
pub fn me(context: Context, caller: Caller) -> Response {
  let person = api_caller.person(caller)
  use language <- on_success(
    context,
    people.language(context.database, person.id),
  )
  let form_key = case caller {
    api_caller.TokenHolder | api_caller.Program(..) -> None
    api_caller.Browser(visit:, ..) -> Some(visit.form_key)
  }
  case
    {
      let store = rights.postgres(context.database)
      use administrator <- result.try(person_answers.is_administrator(
        store,
        person.id,
      ))
      use review <- result.map(rights.review(store, person: person.id))
      let operator = review.operates && !administrator
      #(administrator, operator, review.company && !review.operates)
    }
  {
    Error(refusal) -> person_answers.refused(refusal)
    Ok(#(administrator, operator, auditor)) ->
      reply.ok(
        [
          #("person", person_json(person)),
          #("form_key", json.nullable(form_key, json.string)),
          #("administrator", json.bool(administrator)),
          // Runs the technical side and names nobody.
          #("operator", json.bool(operator)),
          // Reads what an administrator reads and changes none of it.
          #("auditor", json.bool(auditor)),
          #("language", json.nullable(language, json.string)),
          // Without it there is no button to dictate.
          #("dictation", json.bool(option.is_some(context.media.transcriber))),
          #("speech", json.bool(option.is_some(context.media.speaker))),
          #(
            "setup_available",
            json.bool(option.is_some(setup_api.seals_for(context, person))),
          ),
          #(
            "team_setup_available",
            json.bool(administrator && setup_status.available(context)),
          ),
          #(
            "version_available",
            json.bool(
              option.is_some(updates.installed_version(context, person)),
            ),
          ),
        ],
        200,
      )
  }
}

/// The caller chooses their own interface language, never that of someone else.
pub fn set_language(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use body <- wisp.require_json(request)
  let save = fn(language) {
    use Nil <- on_success(
      context,
      people.set_language(context.database, person.id, language),
    )
    wisp.response(204)
  }
  case decode.run(body, decode.at(["language"], decode.string)) {
    Ok("en") -> save(people.English)
    Ok("ru") -> save(people.Russian)
    Ok(_) | Error(_) -> reply.problem("invalid_body", 422)
  }
}

/// Sign-out needs no live session or provider: the form key comes from the
/// cookie, and a repeat ends nothing twice.
pub fn sign_out(request: Request, context: Context) -> Response {
  let ended = {
    use shown <- result.try(api_caller.shown(request, context, target))
    case shown {
      api_caller.Token | api_caller.Secret(_) ->
        Error(api_caller.Refused(409, "no_browser_session"))
      api_caller.Cookie(cookie:, ..) -> {
        use Nil <- result.try(api_caller.check_form_key(
          request,
          context,
          target,
          people.form_key(cookie),
        ))
        people.sign_out(context.people, cookie:)
        |> result.map_error(api_caller.refused(_, context, target))
      }
    }
  }
  case ended {
    Ok(Nil) -> wisp.response(204) |> cookies.clear_session(request, context)
    Error(refused) -> api_caller.answer(refused)
  }
}

/// `id` is the person in scopes and in "answered by".
fn person_json(person: Person) -> Json {
  json.object([
    #("id", json.string(person.id)),
    #("name", json.string(person.name)),
  ])
}

//// The session of a browser in the public API: how a person signs in here, the
//// sign-in of the local user, who is signed in, and the end of the session.

import gleam/bool
import gleam/crypto
import gleam/dynamic/decode
import gleam/json.{type Json}
import gleam/list
import gleam/option.{None, Some}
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
import hub/sign_in_ways
import people.{type Person}
import rights
import sign_in_providers.{type Stored}
import wisp.{type Request, type Response}

const target = "api"

/// How a person signs in at this installation. It needs no sign-in.
pub fn ways(_request: Request, context: Context) -> Response {
  case context.company {
    None -> reply.ok([#("kind", json.string("token"))], 200)
    Some(first) -> {
      use others <- on_success(context, sign_in_ways.others(context, first))
      let fields = [
        #("kind", json.string("company")),
        #("path", json.string(sign_in_ways.app_path)),
        #("terminal_path", json.string(sign_in_ways.terminal_path)),
      ]
      let others = case others {
        [] -> []
        [_, ..] -> [#("others", json.array(others, other_way))]
      }
      reply.ok(list.append(fields, others), 200)
    }
  }
}

/// Another provider, with the text of its button.
fn other_way(stored: Stored) -> Json {
  json.object([
    #("label", json.string(stored.label)),
    #("path", json.string(sign_in_ways.app_path_of(stored.name))),
    #("terminal_path", json.string(sign_in_ways.terminal_path_of(stored.name))),
  ])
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
  case context.company {
    None -> {
      use signed <- on_success(context, people.sign_in_local(context.people))
      signed_in(signed)
      |> cookies.keep_session(request, context, signed.cookie)
    }
    Some(_) -> {
      use made <- on_success(context, emergency.sign_in(context))
      case made {
        // `emergency off` came first.
        None -> reply.problem("company_sign_in", 409)
        Some(signed) ->
          signed_in(signed)
          |> cookies.keep_emergency(request, context, signed.cookie)
      }
    }
  }
}

fn signed_in(signed: people.SignedIn) -> Response {
  reply.ok(
    [
      #("person", person_json(signed.person)),
      #("form_key", json.string(people.form_key(signed.cookie))),
    ],
    200,
  )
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
  // One read: a role that changes meanwhile is told as it was or as it is.
  case rights.review(rights.postgres(context.database), person: person.id) {
    Error(refusal) -> person_answers.refused(refusal)
    Ok(review) -> {
      let administrator = review.administers
      let operator = review.operates && !administrator
      let auditor = review.company && !review.operates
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

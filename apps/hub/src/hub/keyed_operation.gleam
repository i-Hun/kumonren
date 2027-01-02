//// Launcher callbacks for a granted request, and for resuming its approval.

import agent_keys
import audit
import gleam/bool
import gleam/dict.{type Dict}
import gleam/option.{None, Some}
import gleam/result
import hub/access
import hub/agent_powers
import hub/context.{type Context, Context}
import hub/keyed_body
import hub/keyed_get.{type Failure, Denied, NeedsHuman, Unavailable}
import hub/keyed_policy
import hub/keyed_review.{type Scope, Scope}
import hub/record
import hub/reply
import hub/sandbox_allowance as allowance
import hub/sandbox_record
import hub/turn_access
import hub/turn_sandbox
import wisp.{type Response}

pub fn start(
  context: Context,
  fields: Dict(String, String),
  operation: String,
) -> Response {
  let get = dict.get(fields, _)
  let call = option.from_result(get("call_id"))
  case
    get("key"),
    get("host"),
    get("method"),
    get("path"),
    keyed_body.of(dict.delete(fields, "call_id"))
  {
    Ok(key), Ok(host), Ok(method), Ok(path), Ok(body) -> {
      use context, scope <- authorized(
        context,
        fields,
        operation,
        option.unwrap(call, ""),
      )
      let request = keyed_get.Request(key, host, method, path, body)
      let note = fn(destination, outcome) {
        record.keep(
          context,
          sandbox_record.keyed(
            scope.right.person,
            scope.grant.turn_id,
            method,
            destination,
            outcome,
          ),
        )
      }
      let failed = fn(reason) {
        case reason {
          Denied -> note(None, audit.Denied)
          NeedsHuman -> note(Some(host), audit.Denied)
          Unavailable -> {
            // The operation hold can fail before the grant was checked.
            let checked =
              keyed_get.check(
                context.keyed_get,
                request,
                scope.right,
                scope.hosts,
              )
            let destination = case checked {
              Ok(_) -> Some(host)
              Error(_) -> None
            }
            note(destination, audit.Unconfirmed)
          }
        }
        problem(reason)
      }
      let outcome =
        keyed_get.dispatch(
          context.database,
          operation,
          scope.sandbox,
          scope.grant,
          fn() {
            use _ <- result.try(case call, request.method {
              None, _ | Some(_), "GET" | Some(_), "HEAD" -> Ok(Nil)
              Some(_), _ -> keyed_review.not_prepared(context, scope)
            })
            keyed_get.run(
              context.keyed_get,
              request,
              scope.right,
              scope.hosts,
              fn() {
                keyed_policy.review(context, scope.grant.session_id, method)
              },
            )
          },
        )
      case outcome, call {
        Ok(answer), _ -> {
          note(Some(host), audit.Allowed)
          output(answer)
        }
        Error(NeedsHuman), Some(_) ->
          case keyed_review.prepare(context, scope, request) {
            Ok(Nil) -> {
              note(Some(host), audit.Done)
              wisp.response(202)
            }
            Error(reason) -> failed(reason)
          }
        Error(NeedsHuman), None -> failed(NeedsHuman)
        Error(Denied), _ -> failed(Denied)
        Error(Unavailable), _ -> failed(Unavailable)
      }
    }
    _, _, _, _, _ -> reply.problem("invalid_body", 422)
  }
}

pub fn target(
  context: Context,
  fields: Dict(String, String),
  operation: String,
) -> Response {
  case dict.get(fields, "call_id") {
    Error(Nil) -> reply.problem("invalid_body", 422)
    Ok(call_id) -> {
      use context, scope <- authorized(context, fields, operation, call_id)
      case keyed_review.target(context, scope) {
        Ok(host) -> wisp.response(200) |> wisp.string_body(host)
        Error(reason) -> problem(reason)
      }
    }
  }
}

pub fn resume(
  context: Context,
  fields: Dict(String, String),
  operation: String,
) -> Response {
  case dict.get(fields, "call_id"), dict.get(fields, "host") {
    Ok(call_id), Ok(host) -> {
      use context, scope <- authorized(context, fields, operation, call_id)
      case keyed_review.resume(context, scope, host) {
        Ok(answer) -> output(answer)
        Error(NeedsHuman) -> wisp.response(202)
        Error(Denied) -> problem(Denied)
        Error(Unavailable) -> problem(Unavailable)
      }
    }
    _, _ -> reply.problem("invalid_body", 422)
  }
}

fn authorized(
  context: Context,
  fields: Dict(String, String),
  operation: String,
  call_id: String,
  next: fn(Context, Scope) -> Response,
) -> Response {
  let get = dict.get(fields, _)
  case get("turn_id"), get("token"), get("sandbox") {
    Ok(id), Ok(token), Ok(name) -> {
      use grant <- turn_access.require_proof(context, token, id)
      use right <- turn_access.require_claim(context, grant)
      let refuse = fn() {
        let method = get("method") |> result.unwrap("")
        record.keep(
          context,
          sandbox_record.keyed(
            right.person,
            grant.turn_id,
            method,
            None,
            audit.Denied,
          ),
        )
        problem(Denied)
      }
      use <- bool.lazy_guard(
        grant.agent != "personal"
          || !agent_powers.has_sandbox(grant)
          || option.is_none(access.sandbox(context))
          || name == ""
          || turn_sandbox.is_own(context, right, id, name) != Ok(True),
        refuse,
      )
      case allowance.current(context, grant, right.team) {
        Error(allowance.Unknown) -> refuse()
        Ok(allowed) ->
          case agent_keys.of(context.database, allowed.agents) {
            Error(_) -> refuse()
            Ok(keys) -> {
              let client = keyed_get.without(context.keyed_get, keys)
              next(
                Context(..context, keyed_get: client),
                Scope(grant, right, allowed.hosts, name, operation, call_id),
              )
            }
          }
      }
    }
    _, _, _ -> reply.problem("invalid_body", 422)
  }
}

fn problem(reason: Failure) -> Response {
  case reason {
    Denied -> reply.problem("sandbox_not_allowed", 403)
    NeedsHuman -> reply.problem("sandbox_approval_required", 403)
    Unavailable -> reply.problem("unavailable", 503)
  }
}

fn output(answer: keyed_get.Reply) -> Response {
  let text = keyed_review.output(answer)
  case answer.body {
    None -> wisp.json_response(text, 200)
    Some(_) -> wisp.response(200) |> wisp.string_body(text)
  }
}

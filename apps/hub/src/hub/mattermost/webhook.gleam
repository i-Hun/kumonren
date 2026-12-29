//// The webhook of WhatsApp, the one call of a chat into the hub. A GET asks
//// whether this address is ours, once, when the operator enters it at Meta. A
//// POST brings what was written; its signature is the proof that Meta sent it.

import gleam/crypto
import gleam/http
import gleam/http/request
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/context.{type Context}
import hub/mattermost/settings.{type Webhook}
import hub/reply
import mattermost
import wisp.{type Request, type Response}

/// Bytes of a call; Meta sends at most 3 MB.
const body_limit = 3_500_000

pub fn handle(request: Request, context: Context) -> Response {
  case context.whatsapp {
    None -> wisp.not_found()
    Some(webhook) ->
      case request.method {
        http.Get -> confirm(request, webhook)
        http.Post -> receive(request, context, webhook)
        _ -> wisp.method_not_allowed([http.Get, http.Post])
      }
  }
}

fn confirm(request: Request, webhook: Webhook) -> Response {
  let query = wisp.get_query(request)
  case
    list.key_find(query, "hub.mode"),
    list.key_find(query, "hub.verify_token"),
    list.key_find(query, "hub.challenge")
  {
    Ok("subscribe"), Ok(token), Ok(challenge) ->
      case same(token, webhook.verify_token) {
        True ->
          wisp.ok()
          |> wisp.set_header("content-type", "text/plain; charset=utf-8")
          |> wisp.string_body(challenge)
        False -> reply.problem("unauthorized", 401)
      }
    _, _, _ -> reply.problem("unauthorized", 401)
  }
}

fn same(a: String, b: String) -> Bool {
  crypto.secure_compare(<<a:utf8>>, <<b:utf8>>)
}

fn receive(request: Request, context: Context, webhook: Webhook) -> Response {
  let request = wisp.set_max_body_size(request, body_limit)
  use body <- wisp.require_bit_array_body(request)
  let signed = case request.get_header(request, "x-hub-signature-256") {
    Ok(header) -> mattermost.whatsapp_signed(webhook.app_secret, body, header)
    Error(Nil) -> False
  }
  case signed {
    False -> reply.problem("unauthorized", 401)
    True ->
      case
        mattermost.whatsapp_receive(context.database, webhook.phone_id, body)
      {
        Ok(Ok(Nil)) -> wisp.ok()
        // Meta would send the same bytes again for days.
        Ok(Error(unreadable)) -> {
          wisp.log_warning(
            "whatsapp: a call was not read: " <> string.inspect(unreadable),
          )
          wisp.ok()
        }
        Error(_) -> reply.problem("try_again", 503)
      }
  }
}

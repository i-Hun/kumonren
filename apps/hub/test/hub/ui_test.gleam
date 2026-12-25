import gleam/http
import gleam/http/response
import gleam/json
import gleam/option
import gleam/string
import hub/context.{type Context}
import hub/router
import hub/support
import identity
import sessions
import wisp
import wisp/simulate

pub fn anonymous_test() -> Nil {
  use database <- support.with_database
  let ctx = support.hub(database, option.None)
  let page = router.handle(simulate.request(http.Get, "/"), ctx)
  assert page.status == 200
  assert router.handle(simulate.request(http.Get, "/session/test"), ctx).status
    == 401
  let post =
    simulate.request(http.Post, "/login")
    |> simulate.form_body([#("token", support.access_token)])
  assert router.handle(post, ctx).status == 403
}

fn cookie(page: wisp.Response) -> String {
  let assert Ok(header) = response.get_header(page, "set-cookie")
  let lower = string.lowercase(header)
  assert string.contains(lower, "httponly")
  assert string.contains(lower, "samesite=lax")
  assert string.contains(lower, "secure")
  assert !string.contains(header, support.access_token)
  let assert Ok(#(value, _)) = string.split_once(header, ";")
  value
}

fn hidden(html: String, name: String) -> String {
  let assert Ok(#(_, rest)) =
    string.split_once(html, "name=\"" <> name <> "\" type=\"hidden\" value=\"")
  let assert Ok(#(value, _)) = string.split_once(rest, "\"")
  value
}

fn login(ctx: Context) -> String {
  let page = router.handle(simulate.request(http.Get, "/"), ctx)
  let guest = cookie(page)
  let csrf = hidden(simulate.read_body(page), "csrf")
  let post = fn(token) {
    simulate.request(http.Post, "/login")
    |> simulate.header("cookie", guest)
    |> simulate.form_body([#("csrf", csrf), #("token", token)])
    |> router.handle(ctx)
  }
  assert post("wrong").status == 401
  let result = post(support.access_token)
  assert result.status == 303
  let user = cookie(result)
  assert user != guest
  user
}

pub fn comparison_test() -> Nil {
  use database <- support.with_database
  let ctx = support.hub(database, option.None)
  let user = login(ctx)
  let get = fn(path, cookie) {
    simulate.request(http.Get, path)
    |> simulate.header("cookie", cookie)
    |> router.handle(ctx)
  }
  let form = get("/", user) |> simulate.read_body
  let csrf = hidden(form, "csrf")
  let id = hidden(form, "id")
  let key = hidden(form, "key")
  assert key != id
  let ask = fn(extra) {
    simulate.request(http.Post, "/ask")
    |> simulate.header("cookie", user)
    |> simulate.form_body([
      #("question", "<compare>" <> id),
      #("id", id),
      #("key", key),
      ..extra
    ])
    |> router.handle(ctx)
  }
  assert ask([]).status == 403
  assert ask([#("csrf", "wrong")]).status == 403
  assert sessions.read_session(ctx.turns, session_id: id)
    == Error(sessions.UnknownSession)
  let sent = ask([#("csrf", csrf)])
  assert sent.status == 303
  let assert Ok(path) = response.get_header(sent, "location")
  assert path == "/session/" <> id
  assert ask([#("csrf", csrf)]).status == 303
  let running = simulate.read_body(get(path, user))
  assert string.contains(running, "Running")
  assert hidden(running, "id") == id
  let next = hidden(running, "key")
  assert next != key
  assert next != id
  let assert Ok([entry]) = sessions.read_session(ctx.turns, session_id: id)
  let assert option.Some(turn) = entry.turn
  let #(_, claimed) = support.claim_until(ctx, "<compare>" <> id, 1000)
  assert support.text_of(claimed, "turn_id") == turn.turn_id
  let follow_up = fn(key, question) {
    simulate.request(http.Post, "/ask")
    |> simulate.header("cookie", user)
    |> simulate.form_body([
      #("csrf", hidden(running, "csrf")),
      #("id", id),
      #("key", key),
      #("question", question),
    ])
    |> router.handle(ctx)
  }
  let missing =
    simulate.request(http.Post, "/ask")
    |> simulate.header("cookie", user)
    |> simulate.form_body([
      #("csrf", csrf),
      #("id", id),
      #("question", "missing"),
    ])
    |> router.handle(ctx)
  assert missing.status == 400
  assert follow_up("bad", "invalid key").status == 400
  let follow = "Why " <> id <> "?"
  let posted = follow_up(next, follow)
  assert posted.status == 303
  assert response.get_header(posted, "location") == Ok(path)
  assert follow_up(next, follow).status == 303
  assert follow_up(next, "Different").status == 409
  let pending = simulate.read_body(get(path, user))
  assert string.contains(pending, "Pending correction")
  assert string.contains(pending, follow)
  let assert Ok([_, waiting]) = sessions.read_session(ctx.turns, session_id: id)
  assert waiting.turn == option.None
  let token = support.text_of(claimed, "token")
  let event =
    json.object([
      #("kind", json.string("user")),
      #("sequence", json.int(waiting.sequence)),
      #("text", json.string(follow)),
    ])
  let assert #(200, _) =
    support.call(
      ctx,
      support.Turn(turn.turn_id, token, ""),
      token,
      "events",
      "edit",
      [
        #("events", json.preprocessed_array([event])),
      ],
    )
  let read = simulate.read_body(get(path, user))
  assert string.contains(read, "Correction read")
  assert !string.contains(read, "Pending correction")
  let answer =
    "{\"aggregates\":[],\"deltas\":[{\"store\":\"<script>bad</script>\",\"field\":\"sessions\",\"kind\":\"added\",\"citations\":[{\"report\":\"A\",\"pointer\":\"/rows/0/sessions\",\"value\":1}]}]}"
  let assert Ok(grant) =
    identity.verify_turn_token(
      ctx.turn_key,
      ctx.clock,
      support.text_of(claimed, "token"),
      turn.turn_id,
    )
  let assert Ok(_) =
    sessions.complete_turn(
      ctx.turns,
      turn.turn_id,
      grant.claim_number,
      answer,
      "<draft>",
    )
  assert follow_up(next, follow).status == 303
  let assert Ok([_, delivered]) =
    sessions.read_session(ctx.turns, session_id: id)
  assert delivered.turn == option.None
    && delivered.correction == option.Some(sessions.Read)
  let page = get(path, user)
  let assert Ok(csp) = response.get_header(page, "content-security-policy")
  assert csp
    == "default-src 'none'; style-src 'self'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'"
  assert response.get_header(page, "cache-control") == Ok("no-store")
  let html = simulate.read_body(page)
  assert hidden(html, "id") == id
  assert hidden(html, "key") != next
  assert !string.contains(html, "Running")
  assert string.contains(html, "Correction read")
  assert !string.contains(html, "Queued")
  assert string.contains(html, "&lt;script&gt;bad")
  assert string.contains(html, " · sessions: added")
  assert !string.contains(html, "<script>")
  assert string.contains(html, "&lt;draft&gt;")
  assert string.contains(html, "&lt;compare&gt;")
  assert string.contains(html, "A · /rows/0/sessions = 1")
  assert string.contains(html, "settled $0.000000, held $0.000000")
  assert get(path, user <> "x").status == 401
  let anonymous = router.handle(simulate.request(http.Get, path), ctx)
  assert anonymous.status == 401
  assert !string.contains(simulate.read_body(anonymous), "draft")
}

//// What an answer of a token endpoint means. The body may hold tokens, so no
//// failure repeats more of it than a word.

import gleam/string
import mcp_hub/ports.{GrantOver, ProviderBroken, ProviderSilent}
import mcp_hub/provider/http

fn read(status: Int, body: String) -> Result(String, ports.ProviderError) {
  http.read(status, <<body:utf8>>)
}

pub fn an_answer_is_a_key_a_no_or_nothing_test() -> Nil {
  let grant = "{\"access_token\":\"a\"}"
  assert read(200, grant) == Ok(grant)
  assert read(400, "{\"error\":\"invalid_grant\"}") == Error(GrantOver)
  assert read(503, "{\"error\":\"invalid_grant\"}") == Error(ProviderSilent)
  assert read(429, "") == Error(ProviderSilent)
  assert read(200, "{\"error\":\"bad_refresh_token\"}") == Error(GrantOver)
  assert read(400, "{\"error\":\"invalid_refresh_token\"}") == Error(GrantOver)
  assert read(200, "{\"error\":\"incorrect_client_credentials\"}")
    == Error(ProviderBroken("status 200 incorrect_client_credentials"))
  assert read(401, "{\"error\":\"invalid_client\"}")
    == Error(ProviderBroken("status 401 invalid_client"))
}

pub fn a_failure_repeats_no_secret_test() -> Nil {
  let bare = Error(ProviderBroken("status 400"))
  assert read(400, "{\"error\":\"bad token rt-1\"}") == bare
  assert read(400, "{\"error\":\"" <> string.repeat("a", 41) <> "\"}") == bare
  assert read(400, "rt-1") == bare
  // A redirect is not followed.
  assert read(302, "") == Error(ProviderBroken("status 302"))
  assert read(200, string.repeat(" ", 100_001))
    == Error(ProviderBroken("a long answer"))
  assert http.read(200, <<255>>) == Error(ProviderBroken("no text"))
}

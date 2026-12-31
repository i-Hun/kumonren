//// What a client of an HTTPS issuer does when the loaded settings of the
//// provider name addresses without TLS. The stand-in names only such ones.

import exception
import ffi
import gleam/erlang/process
import gleam/string
import hub/first_administrator_oidc as oidc
import hub/support
import people

pub fn no_request_and_no_browser_leave_an_https_issuer_without_tls_test() -> Nil {
  use database <- support.with_database
  use #(_, settings) <- oidc.company_sign_in(database, [])
  let assert Ok(pid) =
    ffi.oidc_start("sign_in_https_test", settings.issuer, 1000, 0)
  use <- exception.defer(fn() {
    process.unlink(pid)
    process.kill(pid)
  })
  let client = fn(issuer) {
    ffi.oidc_client(
      "sign_in_https_test",
      "team-setup",
      "stand-in-client-secret-for-hs256",
      "https://hub.example/auth/callback",
      issuer,
      1000,
      fn(code) { "refused " <> code },
      fn(detail) { "untrusted " <> detail },
      fn(detail) { "unanswered " <> detail },
    )
  }
  let as_it_is = client(settings.issuer)
  let held = client("https://idp.example.com")
  let loading = Error("unanswered provider_not_ready")
  wait(fn() { ffi.oidc_scopes_supported(as_it_is) != loading }, 80)
  let url = fn(of) { ffi.oidc_sign_in_url(of, ["openid"], "s", "n", "v", []) }
  let assert Ok(address) = url(as_it_is)
  assert string.starts_with(address, "http://")
  assert url(held) == Error("untrusted insecure_endpoint")
  assert ffi.oidc_exchange(held, "HS256.e30", "n", "v")
    == Error("unanswered insecure_endpoint")
  assert ffi.oidc_refresh(held, "token", "subject")
    == Error("unanswered insecure_endpoint")
}

fn wait(ready: fn() -> Bool, left: Int) -> Nil {
  case ready(), left {
    True, _ -> Nil
    False, 0 -> panic as "the settings of the stand-in did not load"
    False, _ -> {
      process.sleep(25)
      wait(ready, left - 1)
    }
  }
}

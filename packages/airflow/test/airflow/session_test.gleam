import airflow/session.{Access, Code, Refresh}
import gleam/option.{None, Some}

pub fn airflow_renews_its_cookies_test() -> Nil {
  let cookies = [#("_token", "old"), #("_access_token", "a")]
  assert session.renewed(cookies, [
      #("set-cookie", "_token=first; Path=/"),
      #("set-cookie", "_token=last=; Path=/; HttpOnly"),
      #("set-cookie", "_access_token=; Max-Age=0"),
      #("set-cookie", "tracker=1"),
      #("location", "/"),
    ])
    == [#("_token", "last=")]
  assert session.renewed(cookies, []) == cookies
}

pub fn a_sealed_session_opens_only_for_its_purpose_test() -> Nil {
  let sealer = session.sealer("0123456789abcdef0123456789abcdef", "data")
  let cookies = [#("session", "ada")]
  let assert Some(sealed) = session.seal(sealer, Access, cookies, until: 10)
  assert session.open(sealer, Access, sealed, now: 9) == Some(cookies)
  assert session.open(sealer, Access, sealed, now: 10) == None
  assert session.open(sealer, Refresh, sealed, now: 9) == None
  assert session.open(sealer, Code("a", "b"), sealed, now: 9) == None
  let other = session.sealer("another-secret-of-thirty-two-letters", "data")
  assert session.open(other, Access, sealed, now: 9) == None
  let other = session.sealer("0123456789abcdef0123456789abcdef", "sales")
  assert session.open(other, Access, sealed, now: 9) == None
}

pub fn a_token_alone_goes_into_both_headers_test() -> Nil {
  assert session.headers([#("session", "a"), #("_token", "t")])
    == [#("cookie", "session=a; _token=t"), #("authorization", "Bearer t")]
  assert session.headers([#("_token", "t"), #("_access_token", "b")])
    == [#("cookie", "_token=t; _access_token=b")]
  assert session.headers([#("session", "a")]) == [#("cookie", "session=a")]
}

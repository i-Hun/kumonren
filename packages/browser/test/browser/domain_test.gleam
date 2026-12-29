import browser/domain
import gleam/list
import gleam/string

pub fn an_origin_is_what_the_page_reports_test() -> Nil {
  let cases = [
    #("https://Example.COM/login?x=1#y", "https://example.com"),
    #("https://example.com:443", "https://example.com"),
    #("HTTPS://example.com:8443/", "https://example.com:8443"),
    #("http://127.0.0.1:8000/a", "http://127.0.0.1:8000"),
    #("http://localhost:80", "http://localhost"),
  ]
  use #(url, origin) <- list.each(cases)
  assert domain.origin(url) == Ok(origin)
}

pub fn an_unsafe_address_has_no_origin_test() -> Nil {
  let cases = [
    "http://example.com", "https://user@example.com",
    "https://evil.com\\@example.com", "https://exa mple.com",
    "https://пример.рф", "https://", "ftp://example.com", "example.com",
    "javascript:alert(1)", "https://example.com:0", "https://example.com:70000",
  ]
  use url <- list.each(cases)
  assert domain.origin(url) == Error(domain.BadAddress)
}

pub fn only_web_addresses_can_be_opened_test() -> Nil {
  assert domain.openable("http://example.com/a?b=c") == Ok(Nil)
  assert domain.openable("HTTPS://example.com") == Ok(Nil)
  let refused = [
    "javascript:alert(1)",
    "data:text/html,x",
    "file:///etc/passwd",
    "https://",
    "https:///x",
    "about:blank",
    "https://a.com/" <> string.repeat("a", 8000),
  ]
  use url <- list.each(refused)
  assert domain.openable(url) == Error(domain.BadAddress)
}

pub fn a_username_and_a_password_have_bounds_test() -> Nil {
  assert domain.username("ann") == Ok(Nil)
  assert domain.username("") == Error(domain.BadUsername)
  assert domain.username(string.repeat("a", 201)) == Error(domain.BadUsername)
  assert domain.password("x") == Ok(Nil)
  assert domain.password("") == Error(domain.BadPassword)
  assert domain.password(string.repeat("a", 1001)) == Error(domain.BadPassword)
}

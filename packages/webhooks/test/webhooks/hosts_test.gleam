//// Where notices may go.

import gleam/list
import gleam/string
import webhooks/hosts.{HostNotListed, InvalidUrl, NotAHost}

fn check(url: String) -> Result(String, hosts.Refused) {
  let assert Ok(listed) =
    hosts.read("hooks.example.com, *.example.org:8443,internal:80")
  hosts.check(url, listed)
}

pub fn a_listed_host_is_reached_at_its_port_test() -> Nil {
  assert check("https://hooks.example.com/in?a=1") == Ok("hooks.example.com")
  assert check("http://hooks.example.com") == Ok("hooks.example.com")
  assert check("https://HOOKS.example.com:443/") == Ok("hooks.example.com")
  assert check("https://a.b.example.org:8443/in") == Ok("a.b.example.org")
  assert check("http://internal/in") == Ok("internal")
}

pub fn no_other_host_is_reached_test() -> Nil {
  use url <- list.each([
    "https://hooks.example.com:8443/", "http://hooks.example.com:5432/",
    "https://evil.hooks.example.com/", "https://hooks.example.com.evil.test/",
    "https://hooks.example.com./", "https://example.org:8443/",
    "https://evilexample.org:8443/", "https://a.example.org/",
    "https://internal/", "http://127.0.0.1/", "http://169.254.169.254/latest",
    "http://localhost:4000/",
  ])
  assert check(url) == Error(HostNotListed) as url
}

pub fn an_odd_address_is_refused_test() -> Nil {
  use url <- list.each([
    "",
    "hooks.example.com",
    "/in",
    "ftp://hooks.example.com/",
    "https://user:password@hooks.example.com/",
    "https:///in",
    "https://evil.test\\@hooks.example.com/",
    "https://evil.test\\a.example.org:8443/",
    "https://b@evil.test@a.example.org:8443/",
    "https://evil.test%2f.a.example.org:8443/",
    "https://hooks.example.com/#in",
    "https://hooks.example.com/a b",
    "https://hooks.example.com/\n",
    "https://hooks.example.com/ü",
    "https://hooks.example.com/" <> string.repeat("a", 2000),
  ])
  assert check(url) == Error(InvalidUrl) as url
}

pub fn an_empty_list_reaches_nothing_test() -> Nil {
  let assert Ok(none) = hosts.read(" , ")
  assert hosts.check("https://hooks.example.com/", none) == Error(HostNotListed)
}

pub fn a_wrong_list_is_refused_test() -> Nil {
  use setting <- list.each([
    "https://hooks.example.com", "*", "*.", "a.*.com", ".example.com",
    "Hooks.example.com", "a:b", "a:1:2", "a b", ":80",
  ])
  assert hosts.read(setting) == Error(NotAHost(setting)) as setting
}

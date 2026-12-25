import gleam/list
import gleam/result
import gleam/string
import sandbox/domain

fn names(text: String) -> Result(List(String), domain.InvalidHost) {
  domain.hosts(text) |> result.map(list.map(_, domain.host_name))
}

pub fn the_list_of_the_operator_is_read_test() -> Nil {
  assert names("") == Ok([])
  assert names(" pypi.org,files.pythonhosted.org, pypi.org,")
    == Ok(["pypi.org", "files.pythonhosted.org"])
  assert names("a.xn--p1ai") == Ok(["a.xn--p1ai"])
}

pub fn a_refusal_says_what_is_wrong_test() -> Nil {
  let long = string.repeat("a.", 126) <> "org"
  assert names("localhost") == Error(domain.NoDomain("localhost"))
  assert names("10.0.0.1") == Error(domain.Address("10.0.0.1"))
  assert names("a_b.org") == Error(domain.InvalidLabel("a_b.org"))
  assert names(long) == Error(domain.HostTooLong(long))
}

pub fn one_wrong_name_refuses_the_whole_list_test() -> Nil {
  let wrong = [
    "*",
    "*.pypi.org",
    "pypi.org:80",
    "https://pypi.org",
    "pypi.org/simple",
    "10.0.0.1",
    "1.1.1.1",
    "::1",
    "localhost",
    "pypi..org",
    "pypi.org.",
    "-a.org",
    "a-.org",
    "Pypi.org",
    "pypi.org files.org",
    "a_b.org",
    string.repeat("a", 64) <> ".org",
    string.repeat("a.", 126) <> "org",
  ]
  use name <- list.each(wrong)
  assert names("pypi.org," <> name) |> result.is_error
}

import gleam/dict
import gleam/option.{None, Some}
import people/ports
import people/provider

pub fn only_a_token_with_the_claim_counts_test() -> Nil {
  let claims = dict.from_list([#("sub", "ada"), #("hd", "acme.example")])
  let required = Some(#("hd", "acme.example"))
  assert provider.admitted(claims, None) == Ok(Nil)
  assert provider.admitted(claims, required) == Ok(Nil)
  let refused = Error(ports.Denied("required claim hd"))
  assert provider.admitted(dict.new(), required) == refused
  assert provider.admitted(claims, Some(#("hd", "other.example"))) == refused
}

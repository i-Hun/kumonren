import gleam/list
import models/domain
import models/refund

pub fn a_provider_that_took_no_request_bills_nothing_test() -> Nil {
  let wait = domain.NotAsked
  list.each([domain.NotConnected, domain.Unusable("tls")], fn(failure) {
    assert refund.is_unbilled(failure)
  })
  list.each([401, 403, 404], fn(status) {
    assert refund.is_unbilled(domain.Refused(status, wait))
    assert refund.is_unbilled(domain.Unproven(status, wait))
  })
  // The page of a proxy may hide an answer that was made.
  list.each([429, 503, 529], fn(status) {
    assert refund.is_unbilled(domain.Refused(status, wait))
    assert !refund.is_unbilled(domain.Unproven(status, wait))
  })
}

pub fn any_doubt_keeps_the_money_held_test() -> Nil {
  let wait = domain.NotAsked
  list.each([202, 302, 400, 408, 413, 422, 500, 502, 504, 524], fn(status) {
    assert !refund.is_unbilled(domain.Refused(status, wait))
    assert !refund.is_unbilled(domain.Unproven(status, wait))
  })
  let codes = ["timeout", "connection", "partial_reply", "cancelled"]
  list.each([domain.ContextOverflow, ..list.map(codes, domain.Lost)], fn(lost) {
    assert !refund.is_unbilled(lost)
  })
}

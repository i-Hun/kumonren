import mcp_calls/call_tool/gateway
import mcp_calls/ports

const admitted = [#("X-Kumonren-Mcp-Admitted", "yes")]

/// Only a 401 behind an admitted call is known to be the server's own.
pub fn a_401_of_the_server_is_told_apart_by_the_mark_of_the_gateway_test() -> Nil {
  let page = <<"<html>":utf8>>
  assert gateway.read(401, admitted, page) == Error(ports.ProviderUnauthorized)
  assert gateway.read(401, admitted, <<255>>)
    == Error(ports.ProviderUnauthorized)
  assert gateway.read(401, [], page) == Error(ports.TurnedAway(401))
  let other = [#("x-kumonren-mcp-admitted", "Yes")]
  assert gateway.read(401, other, page) == Error(ports.TurnedAway(401))
  assert gateway.read(403, admitted, page) == Error(ports.TurnedAway(403))
  assert gateway.read(429, admitted, page) == Error(ports.TurnedAway(429))
  let hub = "{\"error\":\"kumonren refused: unauthorized\"}"
  assert gateway.read(401, admitted, <<hub:utf8>>) == Ok(hub)
  assert gateway.read(200, admitted, <<hub:utf8>>) == Ok(hub)
}

-- Whether a chain has passed over a route of the request or had a send refused.
select
  exists(select 1 from models.route_skip where request_id = $1)
  or exists(select 1 from models.refused_send where request_id = any($2))
    as touched;

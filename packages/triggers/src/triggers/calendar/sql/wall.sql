-- What the clock of the zone shows at this instant, both in seconds since 1970.
select extract(epoch from (to_timestamp($1::bigint) at time zone $2::text))::bigint as seconds;

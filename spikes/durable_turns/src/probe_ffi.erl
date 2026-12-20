-module(probe_ffi).
-export([snapshot/0, blocked/0]).

snapshot() ->
    Row = durable_ffi:query(
        "SELECT string_agg(item, ',' ORDER BY item) FROM ("
        "SELECT owner||':'||agent||':'||id||':'||answer||':'||"
        "count(value)||CASE WHEN bool_and(value=answer) THEN '' ELSE '!' END AS item "
        "FROM turns LEFT JOIN effects USING(owner,agent,id) GROUP BY owner,agent,id,answer) s;"),
    io:format("DB owner:agent:key:answer:effects ~s~n", [Row]), Row.

blocked() -> blocked(100).
blocked(0) -> error(no_lock_wait);
blocked(N) ->
    case durable_ffi:query("SELECT count(*) FROM pg_stat_activity WHERE datname=current_database() AND cardinality(pg_blocking_pids(pid))>0;") of
        <<"1">> -> io:format("DB confirmed one blocked session~n"), nil;
        <<"0">> -> timer:sleep(10), blocked(N-1)
    end.

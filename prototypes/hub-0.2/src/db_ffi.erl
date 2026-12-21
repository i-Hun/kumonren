-module(db_ffi).
-export([reset/0, counts/0, answer/1, draft/1, audit/1, usage_rows/1,
         ledger_rows/1, reservation_rows/1, tool_calls/1, trial_state/1,
         metrics/1, admit/8, turn_active/2, record_tool/9, force_headroom/2,
         reserve/7, settle/12, save_draft/4, finish/5, fail/4, reconcile/0,
         idle_tx_probe/0, session_insert/5, session_get/1, session_revoke/1,
         hold_state/1, env/1, trial_meta/1, draft_rows/1, tamper_ledger/1,
         settle_replay/3, budget_rows/0, cancel_finish/2, lose_trial/3,
         event_token/4, events_from/2, acked_seq/1, stream_check/1,
         request_cancel/1, cancel_requested/1, running_trials/0,
         stale_trials/1, epoch/0, epoch_bump/0]).

-define(PERIOD, <<"2026-12">>).
-define(ACCOUNTS, [<<"owner">>, <<"recsys">>]).

%% Every user value reaches PostgreSQL as a bind parameter. The psql meta
%% argument must stay on one line: quotes are doubled; control characters and
%% DEL become three-digit octal escapes, backslash becomes a doubled backslash.
hp(Bin) when is_atom(Bin) -> hp(atom_to_binary(Bin, utf8));
hp(Bin) when is_binary(Bin) ->
    Bytes = binary_to_list(Bin),
    Escaped = [escape_byte(C) || C <- Bytes],
    [$', Escaped, $'].

escape_byte(39) -> "''";
escape_byte(92) -> [92, 92];
escape_byte(C) when C < 32; C =:= 127 ->
    D2 = C div 64,
    D1 = (C div 8) rem 8,
    D0 = C rem 8,
    [92, $0 + D2, $0 + D1, $0 + D0];
escape_byte(C) -> C.

open() ->
    open_port({spawn_executable, os:find_executable("psql")},
        [binary, {line, 1048576}, exit_status, stderr_to_stdout,
         {args, ["-XqAt", "-v", "ON_ERROR_STOP=1", "-F", "\t", "-f", "-"]}]).

send(P, Sql, []) ->
    catch port_command(P, [Sql, "\n\\echo __end__\n"]);
send(P, Sql, Params) ->
    Flat = iolist_to_binary(Sql),
    ParamSql = string:trim(Flat, trailing, ";"),
    catch port_command(P, [ParamSql, "\n\\bind ", lists:join(" ", Params),
                           "\n\\g\n\\echo __end__\n"]).

exec(P, Sql, Params) ->
    case send(P, Sql, Params) of
        true -> collect(P, []);
        _ -> {error, closed}
    end.

collect(P, Acc) ->
    receive
        {P, {data, {eol, <<"__end__">>}}} ->
            {ok, lists:reverse(Acc)};
        {P, {data, {eol, Line}}} ->
            collect(P, [binary:split(Line, <<"\t">>, [global]) | Acc]);
        {P, {data, Partial}} ->
            collect(P, [Partial | Acc]);
        {P, {exit_status, Code}} ->
            {error, {psql, Code, lists:reverse(Acc)}}
    after 15000 ->
        catch port_close(P),
        {error, timeout}
    end.

close(P) ->
    catch port_close(P),
    receive {P, {exit_status, _}} -> ok after 20 -> ok end.

with_db(Fun) ->
    P = open(),
    try Fun(P) of
        Result -> close(P), Result
    catch Class:Reason:Stack ->
        catch close(P),
        erlang:raise(Class, Reason, Stack)
    end.

tx(P, Fun) ->
    case exec(P, "BEGIN;", []) of
        {ok, _} ->
            case Fun(P) of
                {ok, Value} ->
                    case exec(P, "COMMIT;", []) of
                        {ok, _} -> {ok, Value};
                        Error -> Error
                    end;
                {error, Reason} ->
                    _ = exec(P, "ROLLBACK;", []),
                    {error, Reason}
            end;
        Error -> Error
    end.

row(P, Sql, Params) ->
    case exec(P, Sql, Params) of
        {ok, [Row | _]} -> {ok, Row};
        {ok, []} -> {error, none};
        Error -> Error
    end.

scalar(P, Sql, Params) ->
    case row(P, Sql, Params) of
        {ok, [Value]} -> {ok, Value};
        Other -> Other
    end.

to_int(Bin) -> binary_to_integer(Bin).

bool_bin(true) -> <<"true">>;
bool_bin(false) -> <<"false">>.

bool_from_bin(<<"true">>) -> true;
bool_from_bin(<<"false">>) -> false;
bool_from_bin(<<"t">>) -> true;
bool_from_bin(<<"f">>) -> false.

json_bin(Term) -> iolist_to_binary(json:encode(Term)).

%% ---------------------------------------------------------------- fixtures

reset() ->
    Db = os:getenv("PGDATABASE"),
    Allowed = os:getenv("I2_ALLOW_RESET"),
    case {Db, Allowed} of
        {Name, "1"} when is_list(Name) ->
            case Name of
                "i2_test" -> reset_db();
                _ -> erlang:error(reset_forbidden)
            end;
        _ -> erlang:error(reset_forbidden)
    end.

reset_db() ->
    with_db(fun(P) ->
        {ok, _} = exec(P,
            "TRUNCATE principals, agents, sessions, trials, turns, tool_calls, "
            "budget_counters, holds, reservations, usage, ledger, drafts, answers, "
            "audit_events, turn_events, cancellations, hub_state "
            "RESTART IDENTITY CASCADE;"
            "INSERT INTO principals VALUES "
            "('owner','human'),('atlas-comparer','agent');"
            "INSERT INTO agents VALUES "
            "('atlas-comparer','atlas-comparer','comparer');"
            "INSERT INTO hub_state VALUES ('epoch',1);"
            "INSERT INTO budget_counters(account, period, \"limit\", settled, reserved) "
            "VALUES ('owner','2026-12',1000000000,0,0),"
            "('recsys','2026-12',1000000000,0,0);", []),
        nil
    end).

counts() ->
    with_db(fun(P) ->
        {ok, Row} = row(P,
            "SELECT (SELECT count(*) FROM trials),"
            "(SELECT count(*) FROM turns),"
            "(SELECT count(*) FROM tool_calls),"
            "(SELECT count(*) FROM holds),"
            "(SELECT count(*) FROM reservations),"
            "(SELECT count(*) FROM usage),"
            "(SELECT count(*) FROM ledger),"
            "(SELECT count(*) FROM drafts),"
            "(SELECT count(*) FROM answers),"
            "(SELECT count(*) FROM audit_events),"
            "(SELECT count(*) FROM sessions);", []),
        [T, Tu, Tc, H, R, U, L, D, A, E, S] = Row,
        {counts, to_int(T), to_int(Tu), to_int(Tc), to_int(H), to_int(R),
         to_int(U), to_int(L), to_int(D), to_int(A), to_int(E), to_int(S)}
    end).

env(Key) when is_binary(Key) ->
    env(binary_to_list(Key));
env(Key) ->
    case os:getenv(Key) of
        false -> {error, <<"missing">>};
        "" -> {error, <<"missing">>};
        Value -> {ok, list_to_binary(Value)}
    end.

%% ---------------------------------------------------------------- reads

answer(TrialId) ->
    with_db(fun(P) ->
        case row(P, "SELECT body, digest FROM answers WHERE trial_id=$1;",
                  [hp(TrialId)]) of
            {ok, [Body, Digest]} -> {ok, {answer, Body, Digest}};
            {error, none} -> {error, denied};
            Error -> Error
        end
    end).

draft(TrialId) ->
    with_db(fun(P) ->
        case row(P, "SELECT encode(convert_to(body,'UTF8'),'hex'), digest "
                    "FROM drafts WHERE trial_id=$1 "
                    "ORDER BY draft_id DESC LIMIT 1;", [hp(TrialId)]) of
            {ok, [BodyHex, Digest]} -> {ok, {draft, unhex(BodyHex), Digest}};
            {error, none} -> {error, denied};
            Error -> Error
        end
    end).

unhex(Hex) -> binary:decode_hex(Hex).

audit(TrialId) ->
    with_db(fun(P) ->
        case exec(P, "SELECT seq, kind, payload::text FROM audit_events "
                     "WHERE trial_id=$1 ORDER BY seq;", [hp(TrialId)]) of
            {ok, Rows} ->
                [{audit_row, to_int(Seq), Kind, Payload}
                 || [Seq, Kind, Payload] <- Rows];
            _ -> []
        end
    end).

usage_rows(TrialId) ->
    with_db(fun(P) ->
        case exec(P, "SELECT request_id, status, provisional::text, "
                     "input_tokens, output_tokens, cache_tokens, cost_micro, "
                     "model_requested, model_actual, route, evidence "
                     "FROM usage WHERE trial_id=$1 ORDER BY request_id;",
                  [hp(TrialId)]) of
            {ok, Rows} -> [usage_row_tuple(Row) || Row <- Rows];
            _ -> []
        end
    end).

usage_row_tuple([RequestId, Status, Prov, In, Out, Cache, Cost, MReq, MAct,
                 Route, Evidence]) ->
    {usage_row, RequestId, Status, bool_from_bin(Prov), to_int(In), to_int(Out),
     to_int(Cache), to_int(Cost), MReq, MAct, Route, Evidence}.

ledger_rows(TrialId) ->
    with_db(fun(P) ->
        case exec(P, "SELECT l.request_id, l.account, l.seq, l.kind, "
                     "l.amount_micro, l.reason, l.price_version "
                     "FROM ledger l JOIN reservations r ON r.request_id=l.request_id "
                     "WHERE r.trial_id=$1 ORDER BY l.request_id, l.account, l.seq;",
                  [hp(TrialId)]) of
            {ok, Rows} ->
                [{ledger_row, Req, Acc, to_int(Seq), Kind, to_int(Amount), Reason,
                  Price}
                 || [Req, Acc, Seq, Kind, Amount, Reason, Price] <- Rows];
            _ -> []
        end
    end).

reservation_rows(TrialId) ->
    with_db(fun(P) ->
        case exec(P, "SELECT request_id, state, maximum_micro, input_bound, "
                     "max_tokens, price_version FROM reservations "
                     "WHERE trial_id=$1 ORDER BY request_id;", [hp(TrialId)]) of
            {ok, Rows} ->
                [{reservation_row, Req, State, to_int(Max), to_int(Bound),
                  to_int(MaxTok), Price}
                 || [Req, State, Max, Bound, MaxTok, Price] <- Rows];
            _ -> []
        end
    end).

tool_calls(TrialId) ->
    with_db(fun(P) ->
        case exec(P, "SELECT tool, status, args_digest, result_digest, duration_ms "
                     "FROM tool_calls WHERE trial_id=$1 ORDER BY finished_at, call_id;",
                  [hp(TrialId)]) of
            {ok, Rows} ->
                [{tool_call_row, Tool, Status, Args, Result, to_int(Dur)}
                 || [Tool, Status, Args, Result, Dur] <- Rows];
            _ -> []
        end
    end).

trial_state(TrialId) ->
    with_db(fun(P) ->
        case row(P, "SELECT state, coalesce(failure,'') FROM trials "
                    "WHERE trial_id=$1;", [hp(TrialId)]) of
            {ok, [State, Failure]} -> {ok, {trial_state, State, Failure}};
            {error, none} -> {error, denied};
            Error -> Error
        end
    end).

metrics(TrialId) ->
    with_db(fun(P) ->
        Sql = "SELECT t.state, coalesce(t.failure,''), coalesce(t.duration_ms,0), "
              "(SELECT count(*) FROM usage WHERE trial_id=t.trial_id), "
              "(SELECT count(*) FROM ledger l JOIN reservations r "
              " ON r.request_id=l.request_id WHERE r.trial_id=t.trial_id), "
              "(SELECT count(*) FROM audit_events WHERE trial_id=t.trial_id), "
              "(SELECT count(*) FROM tool_calls WHERE trial_id=t.trial_id), "
              "(SELECT count(*) FROM reservations WHERE trial_id=t.trial_id), "
              "coalesce((SELECT digest FROM answers WHERE trial_id=t.trial_id),''), "
              "coalesce((SELECT digest FROM drafts WHERE trial_id=t.trial_id "
              " ORDER BY draft_id DESC LIMIT 1),'') "
              "FROM trials t WHERE t.trial_id=$1;",
        case row(P, Sql, [hp(TrialId)]) of
            {ok, [State, Failure, Dur, U, L, A, T, R, Ans, Drf]} ->
                {ok, {metrics, State, Failure, to_int(Dur), to_int(U), to_int(L),
                      to_int(A), to_int(T), to_int(R), Ans, Drf}};
            {error, none} -> {error, denied};
            Error -> Error
        end
    end).

hold_state(TrialId) ->
    with_db(fun(P) ->
        case row(P, "SELECT drawn, state, amount FROM holds WHERE trial_id=$1;",
                  [hp(TrialId)]) of
            {ok, [Drawn, State, Amount]} ->
                {ok, {hold, to_int(Drawn), State, to_int(Amount)}};
            {error, none} -> {error, denied};
            Error -> Error
        end
    end).

%% ---------------------------------------------------------------- admit

admit(EventId, TrialId, TurnId, Jti, ClaimsJson, HoldId, HoldAmount, Model) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case exec(T, "SELECT trial_id FROM trials WHERE trial_id=$1;", [hp(TrialId)]) of
                {ok, []} ->
                    {ok, _} = exec(T,
                        "INSERT INTO trials(trial_id, principal, agent_id, model, state) "
                        "VALUES($1,'owner','atlas-comparer',$2,'running');",
                        [hp(TrialId), hp(Model)]),
                    {ok, EpochBin} = scalar(T,
                        "SELECT value FROM hub_state WHERE key='epoch';", []),
                    {ok, _} = exec(T,
                        "INSERT INTO turns(turn_id, trial_id, jti, claims, state, epoch) "
                        "VALUES($1,$2,$3,$4::jsonb,'running',$5);",
                        [hp(TurnId), hp(TrialId), hp(Jti), hp(ClaimsJson),
                         EpochBin]),
                    {ok, _} = exec(T,
                        "INSERT INTO holds(hold_id, trial_id, owner, purpose, binding, "
                        "period, amount, drawn, state) "
                        "VALUES($1,$2,'owner','trial',$2,$3,$4,0,'open');",
                        [hp(HoldId), hp(TrialId), hp(?PERIOD),
                         integer_to_list(HoldAmount)]),
                    append_audit(T, EventId, TrialId, <<"trial.admitted">>,
                        #{<<"trial_id">> => TrialId, <<"turn_id">> => TurnId,
                          <<"model">> => Model,
                          <<"hold_amount">> => HoldAmount,
                          <<"binding">> => TrialId}),
                    append_event(T, TrialId, TurnId, <<"turn.started">>,
                        #{<<"trial_id">> => TrialId, <<"turn_id">> => TurnId,
                          <<"model">> => Model,
                          <<"epoch">> => to_int(EpochBin)}),
                    {ok, nil};
                {ok, _} -> {error, conflict};
                Error -> Error
            end
        end)
    end).

turn_active(Jti, TrialId) ->
    with_db(fun(P) ->
        case exec(P, "SELECT r.trial_id FROM turns t JOIN trials r ON r.trial_id=t.trial_id "
                     "WHERE t.jti=$1 AND t.trial_id=$2 AND t.state='running' "
                     "AND r.state='running' LIMIT 1;", [hp(Jti), hp(TrialId)]) of
            {ok, [_ | _]} -> true;
            _ -> false
        end
    end).

record_tool(StartEventId, FinishEventId, CallId, TrialId, Tool, ArgsDigest,
            Status, ResultDigest, DurationMs) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case row(T, "SELECT state FROM trials WHERE trial_id=$1 FOR UPDATE;",
                     [hp(TrialId)]) of
                {ok, [<<"running">>]} ->
                    {ok, _} = exec(T,
                        "INSERT INTO tool_calls(call_id, trial_id, tool, args_digest, "
                        "status, result_digest, duration_ms) "
                        "VALUES($1,$2,$3,$4,$5,$6,$7);",
                        [hp(CallId), hp(TrialId), hp(Tool), hp(ArgsDigest), hp(Status),
                         hp(ResultDigest), integer_to_list(DurationMs)]),
                    TurnId = turn_for(T, TrialId),
                    Started = #{<<"call_id">> => CallId, <<"tool">> => Tool,
                                <<"args_digest">> => ArgsDigest},
                    Finished = #{<<"call_id">> => CallId, <<"status">> => Status,
                                 <<"result_digest">> => ResultDigest,
                                 <<"duration_ms">> => DurationMs},
                    append_audit(T, StartEventId, TrialId,
                                 <<"tool_call.started">>, Started),
                    append_audit(T, FinishEventId, TrialId,
                                 <<"tool_call.finished">>, Finished),
                    append_event(T, TrialId, TurnId, <<"tool_call.started">>,
                                 Started),
                    append_event(T, TrialId, TurnId, <<"tool_call.finished">>,
                                 Finished),
                    {ok, nil};
                _ -> {error, denied}
            end
        end)
    end).

%% ---------------------------------------------------------------- budget

force_headroom(Account, Headroom) ->
    with_db(fun(P) ->
        {ok, _} = exec(P, "UPDATE budget_counters SET \"limit\" = settled + reserved + $1 "
                          "WHERE account=$2 AND period=$3;",
                       [integer_to_list(Headroom), hp(Account), hp(?PERIOD)]),
        nil
    end).

reserve(RequestId, TrialId, Model, PriceVersion, InputBound, MaxTokens, MaxMicro) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case row(T, "SELECT state FROM trials WHERE trial_id=$1 FOR UPDATE;",
                     [hp(TrialId)]) of
                {ok, [<<"running">>]} ->
                    reserve_hold(T, RequestId, TrialId, Model, PriceVersion,
                                 InputBound, MaxTokens, MaxMicro);
                {ok, _} -> {error, denied};
                {error, none} -> {error, denied};
                Error -> Error
            end
        end)
    end).

reserve_hold(T, RequestId, TrialId, Model, PriceVersion, InputBound, MaxTokens,
             MaxMicro) ->
    case row(T, "SELECT hold_id, amount, drawn, state FROM holds "
                "WHERE trial_id=$1 FOR UPDATE;", [hp(TrialId)]) of
        {ok, [HoldId, Amount, Drawn, State]} ->
            Head = to_int(Drawn) + MaxMicro,
            case {State, Head > to_int(Amount)} of
                {<<"open">>, false} -> reserve_counters(
                    T, RequestId, TrialId, Model, PriceVersion, InputBound,
                    MaxTokens, MaxMicro, HoldId);
                {<<"open">>, true} -> {error, quota_exhausted};
                _ -> {error, denied}
            end;
        {error, none} -> {error, denied};
        Error -> Error
    end.

reserve_counters(T, RequestId, TrialId, Model, PriceVersion, InputBound,
                 MaxTokens, MaxMicro, HoldId) ->
    case exec(T, "SELECT account, \"limit\", settled, reserved FROM budget_counters "
                 "WHERE period=$1 ORDER BY account FOR UPDATE;", [hp(?PERIOD)]) of
        {ok, Rows} ->
            case [Acc || [Acc, _, _, _] <- Rows] of
                ?ACCOUNTS ->
                    Bad = lists:any(fun([_, Limit, Settled, Reserved]) ->
                        to_int(Settled) + to_int(Reserved) + MaxMicro
                            > to_int(Limit)
                    end, Rows),
                    case Bad of
                        true -> {error, quota_exhausted};
                        false -> reserve_insert(T, RequestId, TrialId, Model,
                            PriceVersion, InputBound, MaxTokens, MaxMicro, HoldId)
                    end;
                _ -> {error, denied}
            end;
        Error -> Error
    end.

reserve_insert(T, RequestId, TrialId, Model, PriceVersion, InputBound,
               MaxTokens, MaxMicro, HoldId) ->
    {ok, _} = exec(T, "UPDATE budget_counters SET reserved = reserved + $1 "
                      "WHERE period=$2;",
                   [integer_to_list(MaxMicro), hp(?PERIOD)]),
    {ok, _} = exec(T, "UPDATE holds SET drawn = drawn + $1 WHERE hold_id=$2;",
                   [integer_to_list(MaxMicro), hp(HoldId)]),
    {ok, _} = exec(T, "INSERT INTO reservations(request_id, trial_id, hold_id, "
                      "model_requested, price_version, input_bound, max_tokens, "
                      "maximum_micro, state) "
                      "VALUES($1,$2,$3,$4,$5,$6,$7,$8,'open');",
                   [hp(RequestId), hp(TrialId), hp(HoldId), hp(Model),
                    hp(PriceVersion), integer_to_list(InputBound),
                    integer_to_list(MaxTokens), integer_to_list(MaxMicro)]),
    {ok, {reservation, RequestId, MaxTokens, MaxMicro, InputBound}}.

settle(EventId, RequestId, Status, Provisional, InTok, OutTok, CacheTok,
       CostMicro, ModelRequested, ModelActual, Route, Evidence) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case row(T, "SELECT trial_id, hold_id, state, maximum_micro, "
                        "model_requested FROM reservations "
                        "WHERE request_id=$1 FOR UPDATE;", [hp(RequestId)]) of
                {ok, [TrialId, HoldId, <<"open">>, MaxBin, _MReq]} ->
                    settle_open(T, EventId, RequestId, TrialId, HoldId, MaxBin,
                                Status, Provisional, InTok, OutTok, CacheTok,
                                CostMicro, ModelRequested, ModelActual, Route,
                                Evidence);
                {ok, [_, _, <<"settled">>, _, _]} ->
                    settle_existing(T, RequestId, Status, Provisional, InTok,
                                    OutTok, CacheTok, CostMicro, ModelRequested,
                                    ModelActual, Route, Evidence);
                {ok, [_, _, _, _, _]} -> {error, conflict};
                {error, none} -> {error, denied};
                Error -> Error
            end
        end)
    end).

settle_existing(T, RequestId, Status, Provisional, InTok, OutTok, CacheTok,
                CostMicro, ModelRequested, ModelActual, Route, Evidence) ->
    case row(T, "SELECT status, provisional::text, input_tokens, output_tokens, "
                "cache_tokens, cost_micro, model_requested, model_actual, route, "
                "evidence FROM usage WHERE request_id=$1;", [hp(RequestId)]) of
        {ok, [S, P, I, O, C, Cost, MReq, MAct, R, Ev]} ->
            Same = S =:= Status andalso Cost =:= integer_to_binary(CostMicro)
                   andalso Ev =:= Evidence
                   andalso bool_from_bin(P) =:= Provisional,
            case Same of
                true ->
                    {ok, {usage_row, RequestId, S, bool_from_bin(P), to_int(I),
                          to_int(O), to_int(C), to_int(Cost), MReq, MAct, R, Ev}};
                false -> {error, conflict}
            end;
        {error, none} -> {error, conflict};
        Error -> Error
    end.

settle_open(T, EventId, RequestId, TrialId, HoldId, MaxBin, Status, Provisional,
            InTok, OutTok, CacheTok, CostMicro, ModelRequested, ModelActual,
            Route, Evidence) ->
    Maximum = to_int(MaxBin),
    Final = case Provisional of
        true -> Maximum;
        false -> CostMicro
    end,
    case Final >= 0 andalso Final =< Maximum of
        false -> {error, conflict};
        true ->
            case exec(T, "SELECT account, \"limit\", settled, reserved "
                         "FROM budget_counters WHERE period=$1 "
                         "ORDER BY account FOR UPDATE;", [hp(?PERIOD)]) of
                {ok, [_ | _]} ->
                    settle_apply(T, EventId, RequestId, TrialId, HoldId, Maximum,
                                 Final, Status, Provisional, InTok, OutTok,
                                 CacheTok, ModelRequested, ModelActual, Route,
                                 Evidence);
                Error -> Error
            end
    end.

settle_apply(T, EventId, RequestId, TrialId, HoldId, Maximum, Final, Status,
             Provisional, InTok, OutTok, CacheTok, ModelRequested, ModelActual,
             Route, Evidence) ->
    {ok, _} = exec(T, "UPDATE budget_counters "
                      "SET reserved = reserved - $1, settled = settled + $2 "
                      "WHERE period=$3;",
                   [integer_to_list(Maximum), integer_to_list(Final), hp(?PERIOD)]),
    {ok, _} = exec(T, "UPDATE holds SET drawn = drawn - $1 WHERE hold_id=$2;",
                   [integer_to_list(Maximum), hp(HoldId)]),
    {ok, _} = exec(T, "UPDATE reservations SET state='settled', settled_at=now() "
                      "WHERE request_id=$1;", [hp(RequestId)]),
    {ok, _} = exec(T, "INSERT INTO usage(request_id, trial_id, status, provisional, "
                      "input_tokens, output_tokens, cache_tokens, cost_micro, "
                      "model_requested, model_actual, route, evidence) "
                      "VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12);",
                   [hp(RequestId), hp(TrialId), hp(Status), hp(bool_bin(Provisional)),
                    integer_to_list(InTok), integer_to_list(OutTok),
                    integer_to_list(CacheTok), integer_to_list(Final),
                    hp(ModelRequested), hp(ModelActual), hp(Route), hp(Evidence)]),
    write_ledger(T, RequestId, <<"owner">>, 1, <<"charge">>, Final),
    write_ledger(T, RequestId, <<"recsys">>, 2, <<"charge">>, Final),
    write_ledger(T, RequestId, <<"owner">>, 3, <<"refund">>, Maximum - Final),
    write_ledger(T, RequestId, <<"recsys">>, 4, <<"refund">>, Maximum - Final),
    Payload = #{<<"request_id">> => RequestId, <<"status">> => Status,
                <<"provisional">> => Provisional, <<"input_tokens">> => InTok,
                <<"output_tokens">> => OutTok, <<"cost_micro">> => Final,
                <<"maximum_micro">> => Maximum,
                <<"refund_micro">> => Maximum - Final,
                <<"model_requested">> => ModelRequested,
                <<"model_actual">> => ModelActual, <<"route">> => Route,
                <<"evidence">> => Evidence},
    append_audit(T, EventId, TrialId, <<"usage">>, Payload),
    append_event(T, TrialId, turn_for(T, TrialId), <<"usage">>, Payload),
    {ok, {usage_row, RequestId, Status, Provisional, InTok, OutTok, CacheTok,
          Final, ModelRequested, ModelActual, Route, Evidence}}.

write_ledger(_T, _Req, _Acc, _Seq, _Kind, Amount) when Amount =< 0 -> ok;
write_ledger(T, RequestId, Account, Seq, Kind, Amount) ->
    Reason = case Kind of
        <<"charge">> -> <<"settle_usage">>;
        <<"refund">> -> <<"refund_unused">>
    end,
    {ok, _} = exec(T, "INSERT INTO ledger(request_id, account, period, seq, kind, "
                      "amount_micro, reason, price_version) "
                      "VALUES($1,$2,$3,$4,$5,$6,$7,'p1');",
                   [hp(RequestId), hp(Account), hp(?PERIOD),
                    integer_to_list(Seq), hp(Kind), integer_to_list(Amount),
                    hp(Reason)]),
    ok.

%% ---------------------------------------------------------------- effects

save_draft(EventId, TrialId, Body, Digest) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case row(T, "SELECT state FROM trials WHERE trial_id=$1 FOR UPDATE;",
                     [hp(TrialId)]) of
                {ok, [<<"running">>]} ->
                    {ok, _} = exec(T, "INSERT INTO drafts(trial_id, body, digest, "
                                      "visibility) VALUES($1,$2,$3,'private');",
                                   [hp(TrialId), hp(Body), hp(Digest)]),
                    Payload = #{<<"digest">> => Digest,
                                <<"bytes">> => byte_size(Body)},
                    append_audit(T, EventId, TrialId, <<"draft.saved">>, Payload),
                    append_event(T, TrialId, turn_for(T, TrialId),
                                 <<"draft.saved">>, Payload),
                    {ok, nil};
                _ -> {error, denied}
            end
        end)
    end).

finish(EventId, TrialId, AnswerBody, AnswerDigest, DurationMs) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case row(T, "SELECT state FROM trials WHERE trial_id=$1 FOR UPDATE;",
                     [hp(TrialId)]) of
                {ok, [<<"running">>]} ->
                    append_audit(T, EventId, TrialId, <<"final">>,
                        #{<<"answer_digest">> => AnswerDigest,
                          <<"bytes">> => byte_size(AnswerBody),
                          <<"duration_ms">> => DurationMs}),
                    append_event(T, TrialId, turn_for(T, TrialId), <<"final">>,
                        #{<<"status">> => <<"done">>,
                          <<"answer_digest">> => AnswerDigest,
                          <<"bytes">> => byte_size(AnswerBody)}),
                    {ok, _} = exec(T, "INSERT INTO answers(trial_id, body, digest) "
                                      "VALUES($1,$2,$3);",
                                   [hp(TrialId), hp(AnswerBody), hp(AnswerDigest)]),
                    {ok, _} = exec(T, "UPDATE trials SET state='done', "
                                      "finished_at=now(), duration_ms=$1 "
                                      "WHERE trial_id=$2;",
                                   [integer_to_list(DurationMs), hp(TrialId)]),
                    {ok, _} = exec(T, "UPDATE turns SET state='done', finished_at=now() "
                                      "WHERE trial_id=$1;", [hp(TrialId)]),
                    {ok, _} = exec(T, "UPDATE holds SET state='closed' WHERE trial_id=$1;",
                                   [hp(TrialId)]),
                    {ok, nil};
                _ -> {error, denied}
            end
        end)
    end).

fail(EventId, TrialId, FailureCode, DurationMs) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case row(T, "SELECT state FROM trials WHERE trial_id=$1 FOR UPDATE;",
                     [hp(TrialId)]) of
                {ok, [<<"running">>]} ->
                    release_open(T, TrialId),
                    {ok, _} = exec(T, "UPDATE trials SET state='failed', failure=$1, "
                                      "finished_at=now(), duration_ms=$2 "
                                      "WHERE trial_id=$3;",
                                   [hp(FailureCode), integer_to_list(DurationMs),
                                    hp(TrialId)]),
                    {ok, _} = exec(T, "UPDATE turns SET state='failed', finished_at=now() "
                                      "WHERE trial_id=$1;", [hp(TrialId)]),
                    {ok, _} = exec(T, "UPDATE holds SET state='closed' WHERE trial_id=$1;",
                                   [hp(TrialId)]),
                    append_audit(T, EventId, TrialId, <<"error">>,
                        #{<<"failure">> => FailureCode,
                          <<"duration_ms">> => DurationMs}),
                    append_event(T, TrialId, turn_for(T, TrialId), <<"error">>,
                        #{<<"code">> => FailureCode}),
                    {ok, nil};
                _ -> {error, denied}
            end
        end)
    end).

release_open(T, TrialId) ->
    case exec(T, "SELECT request_id, hold_id, maximum_micro FROM reservations "
                 "WHERE trial_id=$1 AND state='open' FOR UPDATE;", [hp(TrialId)]) of
        {ok, Rows} -> release_rows(T, Rows);
        Error -> Error
    end.

release_rows(_T, []) -> ok;
release_rows(T, [[RequestId, HoldId, MaxBin] | Rest]) ->
    case release_one(T, RequestId, HoldId, to_int(MaxBin)) of
        ok -> release_rows(T, Rest);
        Error -> Error
    end.

release_one(T, RequestId, HoldId, Max) ->
    case exec(T, "UPDATE budget_counters SET reserved = reserved - $1 "
                 "WHERE period=$2;",
              [integer_to_list(Max), hp(?PERIOD)]) of
        {ok, _} ->
            case exec(T, "UPDATE holds SET drawn = drawn - $1 WHERE hold_id=$2;",
                      [integer_to_list(Max), hp(HoldId)]) of
                {ok, _} ->
                    case exec(T, "UPDATE reservations SET state='released', "
                                 "settled_at=now() WHERE request_id=$1;",
                              [hp(RequestId)]) of
                        {ok, _} -> ok;
                        Error -> Error
                    end;
                Error -> Error
            end;
        Error -> Error
    end.

%% ----------------------------------------------------- interruption effects

cancel_finish(EventId, TrialId) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case row(T, "SELECT state FROM trials WHERE trial_id=$1 FOR UPDATE;",
                     [hp(TrialId)]) of
                {ok, [<<"running">>]} ->
                    {ok, _} = exec(T, "UPDATE trials SET state='cancelled', "
                                      "failure='cancelled', finished_at=now() "
                                      "WHERE trial_id=$1;", [hp(TrialId)]),
                    {ok, _} = exec(T, "UPDATE turns SET state='cancelled', "
                                      "finished_at=now() WHERE trial_id=$1;",
                                   [hp(TrialId)]),
                    {ok, _} = exec(T, "UPDATE holds SET state='closed' "
                                      "WHERE trial_id=$1;", [hp(TrialId)]),
                    append_audit(T, EventId, TrialId, <<"cancelled">>,
                                 #{<<"trial_id">> => TrialId}),
                    append_event(T, TrialId, turn_for(T, TrialId), <<"final">>,
                                 #{<<"status">> => <<"cancelled">>}),
                    {ok, nil};
                _ -> {error, denied}
            end
        end)
    end).

lose_trial(EventId, TrialId, Reason) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case row(T, "SELECT state FROM trials WHERE trial_id=$1 FOR UPDATE;",
                     [hp(TrialId)]) of
                {ok, [<<"running">>]} ->
                    TurnId = turn_for(T, TrialId),
                    Drained = case os:getenv("I2_MUTATION") of
                        "kill_release" -> release_open(T, TrialId);
                        _ -> settle_open_max(T, TrialId, Reason)
                    end,
                    case Drained of
                        ok ->
                            {ok, _} = exec(T, "UPDATE trials SET state='interrupted', "
                                              "failure=$1, finished_at=now() "
                                              "WHERE trial_id=$2;",
                                           [hp(Reason), hp(TrialId)]),
                            {ok, _} = exec(T, "UPDATE turns SET state='lost', "
                                              "finished_at=now() WHERE trial_id=$1;",
                                           [hp(TrialId)]),
                            {ok, _} = exec(T, "UPDATE holds SET state='closed' "
                                              "WHERE trial_id=$1;", [hp(TrialId)]),
                            append_audit(T, EventId, TrialId, <<"interrupted">>,
                                         #{<<"reason">> => Reason}),
                            append_event(T, TrialId, TurnId, <<"final">>,
                                         #{<<"status">> => <<"interrupted">>,
                                           <<"reason">> => Reason}),
                            {ok, nil};
                        Error -> Error
                    end;
                _ -> {error, denied}
            end
        end)
    end).

settle_open_max(T, TrialId, Reason) ->
    case exec(T, "SELECT request_id, hold_id, maximum_micro, model_requested "
                 "FROM reservations WHERE trial_id=$1 AND state='open' "
                 "FOR UPDATE;", [hp(TrialId)]) of
        {ok, Rows} -> settle_open_rows(T, TrialId, Reason, Rows);
        Error -> Error
    end.

settle_open_rows(_T, _TrialId, _Reason, []) -> ok;
settle_open_rows(T, TrialId, Reason,
                 [[RequestId, HoldId, MaxBin, ModelRequested] | Rest]) ->
    Max = to_int(MaxBin),
    case settle_apply(
        T, auth_ffi:new_id(<<"ev">>), RequestId, TrialId, HoldId,
        Max, Max, <<"expired">>, true, 0, 0, 0, ModelRequested,
        <<"none">>, <<"none">>, Reason) of
        {ok, _} -> settle_open_rows(T, TrialId, Reason, Rest);
        Error -> Error
    end.

event_token(TrialId, TurnId, Text, MessageIndex) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case exec(T, "SELECT trial_id FROM trials WHERE trial_id=$1;",
                      [hp(TrialId)]) of
                {ok, [_ | _]} ->
                    append_event(T, TrialId, TurnId, <<"token">>,
                        #{<<"text">> => Text,
                          <<"channel">> => <<"content">>,
                          <<"message_index">> => MessageIndex}),
                    {ok, SeqBin} = scalar(T,
                        "SELECT max(seq) FROM turn_events WHERE trial_id=$1;",
                        [hp(TrialId)]),
                    {ok, to_int(SeqBin)};
                {ok, []} -> {error, denied};
                Error -> Error
            end
        end)
    end).

events_from(TrialId, Cursor) ->
    with_db(fun(P) ->
        case exec(P, "SELECT seq, turn_id, kind, payload::text FROM turn_events "
                     "WHERE trial_id=$1 AND seq > $2 ORDER BY seq;",
                  [hp(TrialId), integer_to_list(Cursor)]) of
            {ok, Rows} ->
                [{event, to_int(Seq), TurnId, Kind, Payload}
                 || [Seq, TurnId, Kind, Payload] <- Rows];
            _ -> []
        end
    end).

acked_seq(TrialId) ->
    with_db(fun(P) ->
        case scalar(P, "SELECT coalesce(max(seq),0) FROM turn_events "
                       "WHERE trial_id=$1;", [hp(TrialId)]) of
            {ok, Bin} -> to_int(Bin);
            _ -> 0
        end
    end).

stream_check(TrialId) ->
    with_db(fun(P) ->
        case row(P, "SELECT count(*), coalesce(max(seq),0), "
                    "coalesce(min(seq),0) FROM turn_events WHERE trial_id=$1;",
                  [hp(TrialId)]) of
            {ok, [CountBin, MaxBin, MinBin]} ->
                Count = to_int(CountBin),
                Max = to_int(MaxBin),
                Min = to_int(MinBin),
                case Count =:= Max andalso (Max =:= 0 orelse Min =:= 1) of
                    true -> [];
                    false ->
                        [iolist_to_binary([<<"event_gap count=">>,
                                           integer_to_binary(Count),
                                           <<" max=">>, integer_to_binary(Max),
                                           <<" min=">>, integer_to_binary(Min)])]
                end;
            _ -> [<<"event_gap unreadable">>]
        end
    end).

request_cancel(TrialId) ->
    with_db(fun(P) ->
        case exec(P, "INSERT INTO cancellations(trial_id) VALUES($1) "
                     "ON CONFLICT DO NOTHING;", [hp(TrialId)]) of
            {ok, _} -> {ok, nil};
            Error -> Error
        end
    end).

cancel_requested(TrialId) ->
    with_db(fun(P) ->
        case scalar(P, "SELECT count(*) FROM cancellations WHERE trial_id=$1;",
                    [hp(TrialId)]) of
            {ok, Bin} -> to_int(Bin) > 0;
            _ -> false
        end
    end).

running_trials() ->
    with_db(fun(P) ->
        case exec(P, "SELECT trial_id FROM trials WHERE state='running' "
                     "ORDER BY trial_id;", []) of
            {ok, Rows} -> [Trial || [Trial] <- Rows];
            _ -> []
        end
    end).

stale_trials(CurrentEpoch) ->
    with_db(fun(P) ->
        case exec(P, "SELECT t.trial_id FROM trials t "
                     "JOIN turns tu ON tu.trial_id=t.trial_id "
                     "WHERE t.state='running' AND tu.epoch < $1 "
                     "ORDER BY t.trial_id;",
                  [integer_to_list(CurrentEpoch)]) of
            {ok, Rows} -> [Trial || [Trial] <- Rows];
            _ -> []
        end
    end).

epoch() ->
    with_db(fun(P) ->
        case scalar(P, "SELECT value FROM hub_state WHERE key='epoch';", []) of
            {ok, Bin} -> to_int(Bin);
            _ -> 1
        end
    end).

epoch_bump() ->
    case with_db(fun(P) ->
        tx(P, fun(T) ->
            case row(T, "UPDATE hub_state SET value=value+1 WHERE key='epoch' "
                        "RETURNING value;", []) of
                {ok, [Bin]} -> {ok, to_int(Bin)};
                _ -> {ok, 0}
            end
        end)
    end) of
        {ok, Value} -> Value;
        _ -> 0
    end.

%% ------------------------------------------------------- sessions + audit

session_insert(SessionId, Principal, Agent, Signature, ExpiresEpoch) ->
    with_db(fun(P) ->
        case exec(P, "INSERT INTO sessions(session_id, principal, agent_id, signature, "
                     "expires_epoch) VALUES($1,$2,$3,$4,$5);",
                  [hp(SessionId), hp(Principal), hp(Agent), hp(Signature),
                   integer_to_list(ExpiresEpoch)]) of
            {ok, _} -> {ok, nil};
            Error -> Error
        end
    end).

session_get(SessionId) ->
    with_db(fun(P) ->
        case row(P, "SELECT principal, agent_id, signature, expires_epoch, "
                    "(revoked_at IS NOT NULL) FROM sessions "
                    "WHERE session_id=$1;", [hp(SessionId)]) of
            {ok, [Principal, Agent, Sig, Expires, Revoked]} ->
                {ok, {session, Principal, Agent, Sig, to_int(Expires),
                      Revoked =:= <<"t">> orelse Revoked =:= <<"true">>}};
            {error, none} -> {error, none};
            Error -> Error
        end
    end).

session_revoke(SessionId) ->
    with_db(fun(P) ->
        case exec(P, "UPDATE sessions SET revoked_at=now() "
                     "WHERE session_id=$1;", [hp(SessionId)]) of
            {ok, _} -> ok;
            Error -> Error
        end
    end).

turn_for(P, TrialId) ->
    case exec(P, "SELECT turn_id FROM turns WHERE trial_id=$1 "
                 "ORDER BY started_at DESC LIMIT 1;", [hp(TrialId)]) of
        {ok, [[TurnId] | _]} -> TurnId;
        _ -> <<"unknown">>
    end.

%% Internal helper: must run inside the caller's transaction, which already
%% holds the trial row FOR UPDATE.
append_audit(P, EventId, TrialId, Kind, Payload) ->
    {ok, SeqBin} = scalar(P, "SELECT coalesce(max(seq),0)+1 FROM audit_events "
                             "WHERE trial_id=$1;", [hp(TrialId)]),
    PayloadBin = json_bin(Payload),
    {ok, _} = exec(P, "INSERT INTO audit_events(event_id, trial_id, seq, kind, payload) "
                      "VALUES($1,$2,$3,$4,$5::jsonb);",
                   [hp(EventId), hp(TrialId), SeqBin, hp(Kind), hp(PayloadBin)]),
    ok.

append_event(P, TrialId, TurnId, Kind, Payload) ->
    {ok, SeqBin} = scalar(P, "SELECT coalesce(max(seq),0)+1 FROM turn_events "
                             "WHERE trial_id=$1;", [hp(TrialId)]),
    {ok, _} = exec(P, "INSERT INTO turn_events(trial_id, seq, turn_id, kind, payload) "
                      "VALUES($1,$2,$3,$4,$5::jsonb);",
                   [hp(TrialId), SeqBin, hp(TurnId), hp(Kind),
                    hp(json_bin(Payload))]),
    ok.

%% ---------------------------------------------------------------- reconcile

reconcile() ->
    with_db(fun(P) ->
        Drifts = counter_drifts(P) ++ ledger_drifts(P) ++ usage_drifts(P)
             ++ hold_drifts(P) ++ attribute_drifts(P),
        lists:sort(Drifts)
    end).

counter_drifts(P) ->
    Sql = "SELECT c.account, c.settled, c.reserved, "
          "coalesce((SELECT sum(l.amount_micro) FROM ledger l "
          " WHERE l.account=c.account AND l.period=c.period "
          " AND l.kind='charge'),0), "
          "(SELECT coalesce(sum(r.maximum_micro),0) FROM reservations r "
          " WHERE r.state='open') "
          "FROM budget_counters c WHERE c.period=$1 ORDER BY c.account;",
    case exec(P, Sql, [hp(?PERIOD)]) of
        {ok, Rows} ->
            lists:flatmap(fun([Account, Settled, Reserved, Charged, OpenMax]) ->
                S = drift_if(to_int(Settled) =/= to_int(Charged),
                             <<"counter_settled:", Account/binary>>),
                R = drift_if(to_int(Reserved) =/= to_int(OpenMax),
                             <<"counter_reserved:", Account/binary>>),
                S ++ R
            end, Rows);
        _ -> [<<"counters:unreadable">>]
    end.

ledger_drifts(P) ->
    Orphan = count_query(P, "SELECT count(*) FROM ledger l LEFT JOIN usage u "
                            "ON u.request_id=l.request_id "
                            "WHERE u.request_id IS NULL;", []),
    Unsettled = count_query(P, "SELECT count(*) FROM ledger l "
                               "JOIN reservations r ON r.request_id=l.request_id "
                               "WHERE r.state <> 'settled';", []),
    drift_if(Orphan > 0, <<"ledger:without_usage">>)
    ++ drift_if(Unsettled > 0, <<"ledger:unsettled_reservation">>).

usage_drifts(P) ->
    Sql = "SELECT u.request_id, r.state, u.cost_micro, r.maximum_micro "
          "FROM usage u JOIN reservations r ON r.request_id=u.request_id "
          "ORDER BY u.request_id;",
    case exec(P, Sql, []) of
        {ok, Rows} ->
            lists:flatmap(fun(Row) -> row_drifts(P, Row) end, Rows);
        _ -> [<<"usage:unreadable">>]
    end.

row_drifts(P, [RequestId, State, CostBin, MaxBin]) ->
    Cost = to_int(CostBin),
    Max = to_int(MaxBin),
    Settled = drift_if(State =/= <<"settled">>, <<"usage:", RequestId/binary,
                       ":reservation_state">>),
    Above = drift_if(Cost > Max, <<"usage:", RequestId/binary,
                     ":cost_above_maximum">>),
    Settled ++ Above ++ account_drifts(P, RequestId, Cost, Max).

account_drifts(P, RequestId, Cost, Max) ->
    Sql = "SELECT account, "
          "coalesce(sum(CASE WHEN kind='charge' THEN amount_micro ELSE 0 END),0), "
          "coalesce(sum(CASE WHEN kind='refund' THEN amount_micro ELSE 0 END),0), "
          "count(*) FILTER (WHERE kind='charge'), "
          "count(*) FILTER (WHERE kind='refund') "
          "FROM ledger WHERE request_id=$1 GROUP BY account ORDER BY account;",
    case exec(P, Sql, [hp(RequestId)]) of
        {ok, Rows} ->
            lists:flatmap(fun([Account, Charge, Refund, ChargeCount, RefundCount]) ->
                drifts_for_account(RequestId, Account, to_int(Charge),
                                   to_int(Refund), to_int(ChargeCount),
                                   to_int(RefundCount), Cost, Max)
            end, Rows);
        _ -> [<<"usage:", RequestId/binary, ":ledger_unreadable">>]
    end.

drifts_for_account(RequestId, Account, Charge, Refund, ChargeCount, RefundCount,
                   Cost, Max) ->
    ChargeAmount = drift_if(Charge =/= Cost,
                            <<"usage:", RequestId/binary, ":account:", Account/binary,
                              ":charge">>),
    RefundAmount = drift_if(Refund =/= Max - Cost,
                            <<"usage:", RequestId/binary, ":account:", Account/binary,
                              ":refund">>),
    ChargeRows = drift_if(ChargeCount =/= expected_rows(Cost),
                          <<"usage:", RequestId/binary, ":account:", Account/binary,
                            ":charge_rows">>),
    RefundRows = drift_if(RefundCount =/= expected_rows(Max - Cost),
                          <<"usage:", RequestId/binary, ":account:", Account/binary,
                            ":refund_rows">>),
    ChargeAmount ++ RefundAmount ++ ChargeRows ++ RefundRows.

expected_rows(Amount) when Amount > 0 -> 1;
expected_rows(_) -> 0.

hold_drifts(P) ->
    Sql = "SELECT h.hold_id, h.drawn, h.amount, "
          "coalesce((SELECT sum(r.maximum_micro) FROM reservations r "
          " WHERE r.hold_id=h.hold_id AND r.state='open'),0) "
          "FROM holds h ORDER BY h.hold_id;",
    case exec(P, Sql, []) of
        {ok, Rows} ->
            lists:flatmap(fun([HoldId, Drawn, Amount, OpenSum]) ->
                D = drift_if(to_int(Drawn) =/= to_int(OpenSum),
                             <<"hold:", HoldId/binary, ":drawn">>),
                B = drift_if(to_int(Drawn) > to_int(Amount),
                             <<"hold:", HoldId/binary, ":above_amount">>),
                D ++ B
            end, Rows);
        _ -> [<<"holds:unreadable">>]
    end.

attribute_drifts(P) ->
    Count = count_query(P, "SELECT count(*) FROM ledger "
                           "WHERE price_version <> 'p1' OR period <> $1 "
                           "OR (kind='charge' AND reason <> 'settle_usage') "
                           "OR (kind='refund' AND reason <> 'refund_unused');",
                        [hp(?PERIOD)]),
    drift_if(Count > 0, <<"ledger:attribute">>).

count_query(P, Sql, Params) ->
    case scalar(P, Sql, Params) of
        {ok, Bin} -> to_int(Bin);
        _ -> 0
    end.

drift_if(true, Text) -> [Text];
drift_if(false, _Text) -> [].

idle_tx_probe() ->
    with_db(fun(P) ->
        case scalar(P, "SELECT count(*) FROM pg_stat_activity "
                       "WHERE datname = current_database() "
                       "AND state = 'idle in transaction' "
                       "AND pid <> pg_backend_pid();", []) of
            {ok, Bin} -> to_int(Bin);
            _ -> -1
        end
    end).

%% ------------------------------------------------------- reporting helpers

trial_meta(TrialId) ->
    with_db(fun(P) ->
        Sql = "SELECT state, coalesce(failure,''), "
              "CASE WHEN duration_ms IS NULL THEN 'null' "
              "ELSE duration_ms::text END, model "
              "FROM trials WHERE trial_id=$1;",
        case row(P, Sql, [hp(TrialId)]) of
            {ok, [State, Failure, Duration, Model]} ->
                {ok, {trial_meta, State, Failure, Duration, Model}};
            {error, none} -> {error, none};
            Error -> Error
        end
    end).

draft_rows(TrialId) ->
    with_db(fun(P) ->
        case exec(P, "SELECT digest, encode(convert_to(body,'UTF8'),'hex') "
                     "FROM drafts WHERE trial_id=$1 "
                     "ORDER BY draft_id;", [hp(TrialId)]) of
            {ok, Rows} -> [{draft_row, Digest, unhex(BodyHex)}
                           || [Digest, BodyHex] <- Rows];
            _ -> []
        end
    end).

tamper_ledger(TrialId) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case row(T, "SELECT request_id FROM reservations "
                        "WHERE trial_id=$1 AND state='settled' "
                        "ORDER BY request_id LIMIT 1;", [hp(TrialId)]) of
                {ok, [RequestId]} ->
                    {ok, SeqBin} = scalar(T,
                        "SELECT coalesce(max(seq),0)+1 FROM ledger "
                        "WHERE request_id=$1 AND account='owner';",
                        [hp(RequestId)]),
                    {ok, _} = exec(T,
                        "INSERT INTO ledger(request_id, account, period, seq, kind, "
                        "amount_micro, reason, price_version) "
                        "VALUES($1,'owner',$2,$3,'charge',777,'settle_usage','p1');",
                        [hp(RequestId), hp(?PERIOD), SeqBin]),
                    {ok, nil};
                _ -> {error, denied}
            end
        end)
    end).

budget_rows() ->
    with_db(fun(P) ->
        case exec(P, "SELECT account, \"limit\", settled, reserved "
                     "FROM budget_counters WHERE period=$1 ORDER BY account;",
                  [hp(?PERIOD)]) of
            {ok, Rows} ->
                [{budget_row, Acc, to_int(Limit), to_int(Settled),
                  to_int(Reserved)}
                 || [Acc, Limit, Settled, Reserved] <- Rows];
            _ -> []
        end
    end).

settle_replay(RequestId, CostMicro, Evidence) ->
    with_db(fun(P) ->
        Sql = "SELECT status, provisional::text, input_tokens, output_tokens, "
              "cache_tokens, model_requested, model_actual, route "
              "FROM usage WHERE request_id=$1;",
        case row(P, Sql, [hp(RequestId)]) of
            {ok, [Status, Prov, In, Out, Cache, MReq, MAct, Route]} ->
                settle(auth_ffi:new_id(<<"ev">>), RequestId, Status,
                       bool_from_bin(Prov), to_int(In), to_int(Out),
                       to_int(Cache), CostMicro, MReq, MAct, Route, Evidence);
            {error, none} -> {error, denied};
            Error -> Error
        end
    end).

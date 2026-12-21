-module(inspect_ffi).
-export([reset/0, record_json/1, write_file/2, env/1, exit/1,
         tamper_ledger/1, settle_replay/3, hold_state/1, history_len/0,
         history/0, budget_rows/0, read_file/1]).

budget_rows() -> db_ffi:budget_rows().

read_file(Path) ->
    case file:read_file(Path) of
        {ok, Text} -> {ok, Text};
        _ -> {error, denied}
    end.

reset() ->
    catch engine_ffi:stop(),
    try db_ffi:reset() of
        nil -> {ok, nil}
    catch _:_ -> {error, <<"reset_forbidden">>}
    end.

json_bin(Term) -> iolist_to_binary(json:encode(Term)).

record_json(TrialId) ->
    case db_ffi:trial_meta(TrialId) of
        {ok, {trial_meta, State, Failure, DurationBin, Model}} ->
            Map = #{<<"trial_id">> => TrialId,
                    <<"state">> => State,
                    <<"failure">> => nullable(Failure),
                    <<"model">> => Model,
                    <<"duration_ms">> => duration(DurationBin),
                    <<"tool_calls">> => tool_calls(TrialId),
                    <<"reservations">> => reservations(TrialId),
                    <<"usage">> => usage(TrialId),
                    <<"ledger">> => ledger(TrialId),
                    <<"audit">> => audit(TrialId),
                    <<"drafts">> => drafts(TrialId),
                    <<"answer">> => answer(TrialId),
                    <<"reconcile">> => db_ffi:reconcile()},
            json_bin(Map);
        _ ->
            <<"{}">>
    end.

nullable(<<>>) -> null;
nullable(Bin) -> Bin.

duration(<<"null">>) -> null;
duration(Bin) -> binary_to_integer(Bin).

tool_calls(TrialId) ->
    [#{<<"tool">> => Tool, <<"status">> => Status,
       <<"args_digest">> => Args, <<"result_digest">> => Result,
       <<"duration_ms">> => Dur}
     || {tool_call_row, Tool, Status, Args, Result, Dur}
        <- db_ffi:tool_calls(TrialId)].

reservations(TrialId) ->
    [#{<<"request_id">> => Req, <<"state">> => State,
       <<"maximum_micro">> => Max, <<"input_bound">> => Bound,
       <<"max_tokens">> => MaxTok, <<"price_version">> => Price}
     || {reservation_row, Req, State, Max, Bound, MaxTok, Price}
        <- db_ffi:reservation_rows(TrialId)].

usage(TrialId) ->
    [#{<<"request_id">> => Req, <<"status">> => Status,
       <<"provisional">> => Prov, <<"input_tokens">> => In,
       <<"output_tokens">> => Out, <<"cache_tokens">> => Cache,
       <<"cost_micro">> => Cost, <<"model_requested">> => MReq,
       <<"model_actual">> => MAct, <<"route">> => Route,
       <<"evidence">> => Evidence}
     || {usage_row, Req, Status, Prov, In, Out, Cache, Cost, MReq, MAct, Route,
         Evidence} <- db_ffi:usage_rows(TrialId)].

ledger(TrialId) ->
    [#{<<"request_id">> => Req, <<"account">> => Account,
       <<"seq">> => Seq, <<"kind">> => Kind,
       <<"amount_micro">> => Amount, <<"reason">> => Reason,
       <<"price_version">> => Price}
     || {ledger_row, Req, Account, Seq, Kind, Amount, Reason, Price}
        <- db_ffi:ledger_rows(TrialId)].

audit(TrialId) ->
    [#{<<"seq">> => Seq, <<"kind">> => Kind, <<"payload">> => decode(Payload)}
     || {audit_row, Seq, Kind, Payload} <- db_ffi:audit(TrialId)].

decode(Payload) ->
    try json:decode(Payload) of
        Term -> Term
    catch _:_ -> Payload
    end.

drafts(TrialId) ->
    [#{<<"digest">> => Digest, <<"bytes">> => byte_size(Body),
       <<"body">> => Body}
     || {draft_row, Digest, Body} <- db_ffi:draft_rows(TrialId)].

answer(TrialId) ->
    case db_ffi:answer(TrialId) of
        {ok, {answer, Body, Digest}} ->
            #{<<"digest">> => Digest, <<"body">> => decode(Body)};
        _ -> null
    end.

write_file(Path, Text) ->
    case filelib:ensure_dir(Path) of
        ok ->
            case file:write_file(Path, Text) of
                ok -> {ok, nil};
                _ -> {error, denied}
            end;
        _ -> {error, denied}
    end.

env(Key) -> db_ffi:env(Key).

exit(Code) ->
    erlang:halt(Code).

tamper_ledger(TrialId) -> db_ffi:tamper_ledger(TrialId).

settle_replay(RequestId, CostMicro, Evidence) ->
    db_ffi:settle_replay(RequestId, CostMicro, Evidence).

hold_state(TrialId) ->
    db_ffi:hold_state(TrialId).

history_len() -> engine_ffi:history_len().

history() -> engine_ffi:history().

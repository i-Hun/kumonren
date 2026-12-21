-module(route_ffi).
-export([set_fault/1, fault/0, call_count/0, reset_calls/0, build_input/5,
         call/3, parse_output/1, build_answer/2]).

-define(MODEL, <<"local/rule-compare-v1">>).
-define(SENSITIVE, [<<"email">>, <<"mail">>, <<"sql">>, <<"employee">>,
                    <<"ip_address">>, <<"password">>, <<"secret">>,
                    <<"token">>, <<"phone">>]).

%% ------------------------------------------------------------ test controls

set_fault(Kind) when is_binary(Kind) ->
    persistent_term:put({i1, route_fault}, Kind),
    nil.

fault() -> persistent_term:get({i1, route_fault}, <<"none">>).

call_count() -> persistent_term:get({i1, route_calls}, 0).

reset_calls() ->
    persistent_term:put({i1, route_calls}, 0),
    nil.

bump_calls() ->
    persistent_term:put({i1, route_calls}, call_count() + 1).

%% --------------------------------------------------------------- build input

build_input(TrialId, NameA, TextA, NameB, TextB) ->
    Task = <<"compare the two Atlas reports row by row; report every changed, "
             "added and removed numeric row field with exact citations, and the "
             "total-sessions aggregate">>,
    json_bin(#{<<"trial_id">> => TrialId,
               <<"model">> => ?MODEL,
               <<"task">> => Task,
               <<"docs">> => [#{<<"name">> => NameA, <<"text">> => TextA},
                              #{<<"name">> => NameB, <<"text">> => TextB}]}).

%% -------------------------------------------------------------------- call

call(_RequestId, Model, InputJson) ->
    case Model of
        ?MODEL ->
            bump_calls(),
            case transport(InputJson) of
                {ok, Output, InBytes, OutBytes} ->
                    probe_idle(Output, InBytes, OutBytes);
                Error -> Error
            end;
        _ ->
            {error, denied}
    end.

probe_idle(Output, InBytes, OutBytes) ->
    Idle = db_ffi:idle_tx_probe(),
    case Idle =:= 0 of
        true ->
            {ok, {route_output, Output, InBytes, OutBytes, ?MODEL, ?MODEL, Idle}};
        false ->
            {error, unavailable}
    end.

transport(InputJson) ->
    InBytes = byte_size(InputJson),
    case decode_map(InputJson) of
        {ok, Input} ->
            case input_parts(Input) of
                {ok, TrialId, NameA, TextA, NameB, TextB} ->
                    compare_and_render(TrialId, NameA, TextA, NameB, TextB,
                                       InBytes);
                error -> {error, unavailable}
            end;
        _ -> {error, unavailable}
    end.

input_parts(Input) ->
    TrialId = maps:get(<<"trial_id">>, Input, undefined),
    Docs = maps:get(<<"docs">>, Input, undefined),
    case {is_binary(TrialId), Docs} of
        {true, [DocA, DocB]} when is_map(DocA), is_map(DocB) ->
            case {maps:get(<<"name">>, DocA, undefined),
                  maps:get(<<"text">>, DocA, undefined),
                  maps:get(<<"name">>, DocB, undefined),
                  maps:get(<<"text">>, DocB, undefined)} of
                {NameA, TextA, NameB, TextB}
                        when is_binary(NameA), is_binary(TextA),
                             is_binary(NameB), is_binary(TextB) ->
                    {ok, TrialId, NameA, TextA, NameB, TextB};
                _ -> error
            end;
        _ -> error
    end.

compare_and_render(TrialId, NameA, TextA, NameB, TextB, InBytes) ->
    case {decode_map(TextA), decode_map(TextB)} of
        {{ok, ReportA}, {ok, ReportB}} ->
            case {rows_of(ReportA), rows_of(ReportB)} of
                {{ok, RowsA}, {ok, RowsB}} ->
                    {_Count, Deltas, SumA, SumB} = compare_rows(NameA, RowsA, NameB, RowsB),
                    Output = render(TrialId, Deltas, SumA, SumB, NameA, TextA,
                                    TextB),
                    {ok, Output, InBytes, byte_size(Output)};
                _ -> {error, unavailable}
            end;
        _ -> {error, unavailable}
    end.

rows_of(Report) ->
    case maps:get(<<"rows">>, Report, undefined) of
        Rows when is_list(Rows) ->
            case lists:all(fun(R) -> is_map(R) end, Rows) of
                true -> {ok, Rows};
                false -> error
            end;
        _ -> error
    end.

decode_map(Json) ->
    try json:decode(Json) of
        Map when is_map(Map) -> {ok, Map};
        _ -> error
    catch _:_ -> error
    end.

json_bin(Term) -> iolist_to_binary(json:encode(Term)).

%% ---------------------------------------------------------------- compare

compare_rows(NameA, RowsA, NameB, RowsB) ->
    BMap = lookup_rows(RowsB),
    AStores = lookup_rows(RowsA),
    Work = work_items(RowsA, BMap) ++ extra_b_rows(RowsB, AStores),
    lists:foldl(fun(Item, Acc) -> row_deltas(NameA, NameB, Item, Acc) end,
                {0, [], 0, 0}, Work).

lookup_rows(Rows) ->
    lists:foldl(fun({Index, Row}, Acc) ->
        case maps:get(<<"store">>, Row, undefined) of
            Store when is_binary(Store) ->
                maps:put(Store, {Index, Row}, Acc);
            _ -> Acc
        end
    end, #{}, enumerate(Rows)).

enumerate(Rows) -> enumerate_from(Rows, 0).

enumerate_from([], _Index) -> [];
enumerate_from([Row | Rest], Index) ->
    [{Index, Row} | enumerate_from(Rest, Index + 1)].

work_items(RowsA, BMap) ->
    lists:map(fun({Index, Row}) ->
        Store = maps:get(<<"store">>, Row, undefined),
        case is_binary(Store) andalso maps:get(Store, BMap, undefined) of
            {IndexB, RowB} -> {Index, Row, IndexB, RowB};
            _ -> {Index, Row, undefined, #{}}
        end
    end, enumerate(RowsA)).

extra_b_rows(RowsB, AStores) ->
    lists:filtermap(fun({Index, Row}) ->
        Store = maps:get(<<"store">>, Row, undefined),
        case is_binary(Store) andalso maps:is_key(Store, AStores) of
            false -> {true, {undefined, #{}, Index, Row}};
            _ -> false
        end
    end, enumerate(RowsB)).

row_deltas(NameA, NameB, {IndexA, RowA, IndexB, RowB},
           {Count, Deltas, SumA, SumB}) ->
    Store = store_of(RowA, RowB),
    Keys = fields_of(RowA, RowB),
    {Count2, Deltas2} = lists:foldl(
        fun(Field, {C, Ds}) ->
            case sensitive(Field) of
                true -> {C, Ds};
                false ->
                    Va = maps:get(Field, RowA, undefined),
                    Vb = maps:get(Field, RowB, undefined),
                    delta_for(Field, Store, Va, Vb, NameA, NameB, IndexA,
                              IndexB, C, Ds)
            end
        end, {Count, Deltas}, Keys),
    {Count2, Deltas2, SumA + sessions_of(RowA), SumB + sessions_of(RowB)}.

delta_for(Field, Store, Va, Vb, NameA, NameB, IndexA, IndexB, Count, Deltas) ->
    case {is_integer(Va), is_integer(Vb)} of
        {true, true} when Va =:= Vb ->
            {Count, Deltas};
        {true, true} ->
            PathA = pointer(IndexA, Field),
            PathB = pointer(IndexB, Field),
            Delta = #{<<"id">> => delta_id(Count + 1),
                      <<"kind">> => <<"changed">>,
                      <<"store">> => Store,
                      <<"field">> => Field,
                      <<"path_a">> => PathA,
                      <<"path_b">> => PathB,
                      <<"value_a">> => Va,
                      <<"value_b">> => Vb,
                      <<"delta">> => Vb - Va,
                      <<"delta_pct">> => pct(Vb - Va, Va),
                      <<"citations">> => [citation(NameA, PathA),
                                         citation(NameB, PathB)]},
            {Count + 1, Deltas ++ [Delta]};
        {true, false} ->
            PathA = pointer(IndexA, Field),
            Delta = #{<<"id">> => delta_id(Count + 1),
                      <<"kind">> => <<"removed">>,
                      <<"store">> => Store,
                      <<"field">> => Field,
                      <<"path_a">> => PathA,
                      <<"value_a">> => Va,
                      <<"citations">> => [citation(NameA, PathA)]},
            {Count + 1, Deltas ++ [Delta]};
        {false, true} ->
            PathB = pointer(IndexB, Field),
            Delta = #{<<"id">> => delta_id(Count + 1),
                      <<"kind">> => <<"added">>,
                      <<"store">> => Store,
                      <<"field">> => Field,
                      <<"path_b">> => PathB,
                      <<"value_b">> => Vb,
                      <<"citations">> => [citation(NameB, PathB)]},
            {Count + 1, Deltas ++ [Delta]};
        _ -> {Count, Deltas}
    end.

sessions_of(Row) ->
    case maps:get(<<"sessions">>, Row, undefined) of
        N when is_integer(N) -> N;
        _ -> 0
    end.

store_of(RowA, RowB) ->
    case maps:get(<<"store">>, RowA, undefined) of
        Store when is_binary(Store) -> Store;
        _ ->
            case maps:get(<<"store">>, RowB, undefined) of
                StoreB when is_binary(StoreB) -> StoreB;
                _ -> <<>>
            end
    end.

fields_of(RowA, RowB) ->
    AKeys = lists:sort(maps:keys(RowA)),
    BKeys = lists:sort(maps:keys(RowB)),
    ExtraB = [K || K <- BKeys, K =/= <<"store">>, not maps:is_key(K, RowA)],
    [K || K <- AKeys, K =/= <<"store">>] ++ ExtraB.

pointer(Index, Field) ->
    iolist_to_binary(["/rows/", integer_to_binary(Index), "/", Field]).

citation(Name, Pointer) ->
    <<Name/binary, "#", Pointer/binary>>.

delta_id(N) -> <<"D", (integer_to_binary(N))/binary>>.

pct(Delta, ValueA) when ValueA =:= 0 -> 0.0;
pct(Delta, ValueA) ->
    round(Delta / ValueA * 100 * 100) / 100.0.

sensitive(Key) ->
    Lower = string:lowercase(Key),
    lists:any(fun(Sub) -> binary:match(Lower, Sub) =/= nomatch end, ?SENSITIVE).

%% ------------------------------------------------------------------ render

render(TrialId, Deltas0, SumA, SumB, NameA, TextA, TextB) ->
    Agg = aggregate_map(SumA, SumB),
    Draft0 = draft_text(TrialId, Deltas0, SumA, SumB),
    {Deltas, Draft} = apply_fault(Deltas0, Draft0, NameA, TextA, TextB),
    Output = json_bin(#{<<"schema">> => <<"kumoren.i1.model-output/v1">>,
                        <<"deltas">> => Deltas,
                        <<"aggregates">> => [Agg],
                        <<"draft">> => Draft}),
    Output.

aggregate_map(SumA, SumB) ->
    Delta = SumB - SumA,
    #{<<"name">> => <<"total_sessions_delta">>,
      <<"unit">> => <<"sessions">>,
      <<"value_a">> => SumA,
      <<"value_b">> => SumB,
      <<"value">> => Delta,
      <<"delta_pct">> => pct(Delta, SumA)}.

draft_text(TrialId, Deltas, SumA, SumB) ->
    Header = [<<"DRAFT local/rule-compare-v1">>,
              <<"trial: ", TrialId/binary>>,
              <<"rows: ", (integer_to_binary(length(Deltas)))/binary>>],
    Lines = [delta_line(D) || D <- Deltas],
    AggLine = aggregate_line(SumA, SumB),
    join_lines(Header ++ Lines ++ [AggLine]).

join_lines(Lines) ->
    iolist_to_binary(lists:join(<<" | ">>, Lines)).

delta_line(Delta) ->
    Id = maps:get(<<"id">>, Delta, <<>>),
    Kind = maps:get(<<"kind">>, Delta, <<>>),
    Store = maps:get(<<"store">>, Delta, <<>>),
    Field = maps:get(<<"field">>, Delta, <<>>),
    PathA = side(maps:get(<<"path_a">>, Delta, <<>>)),
    PathB = side(maps:get(<<"path_b">>, Delta, <<>>)),
    Base = [Id, <<" ">>, Kind, <<" ">>, Store, <<".">>, Field, <<" ">>,
            PathA, <<" -> ">>, PathB],
    case Kind of
        <<"changed">> ->
            iolist_to_binary([Base, <<" (">>,
              integer_to_binary(maps:get(<<"value_a">>, Delta, 0)), <<" -> ">>,
              integer_to_binary(maps:get(<<"value_b">>, Delta, 0)),
              <<", delta ">>, integer_to_binary(maps:get(<<"delta">>, Delta, 0)),
              <<", ">>, pct_text(maps:get(<<"delta_pct">>, Delta, 0.0)),
              <<"%)">>]);
        _ ->
            iolist_to_binary(Base)
    end.

side(<<>>) -> <<"-">>;
side(Path) -> Path.

aggregate_line(SumA, SumB) ->
    Delta = SumB - SumA,
    iolist_to_binary([<<"aggregate: total_sessions_delta ">>,
                      integer_to_binary(SumA), <<" -> ">>,
                      integer_to_binary(SumB), <<" delta ">>,
                      integer_to_binary(Delta), <<" ">>,
                      pct_text(pct(Delta, SumA)), <<"%">>]).

pct_text(Pct) when is_float(Pct) -> iolist_to_binary(io_lib:format("~p", [Pct]));
pct_text(Pct) -> integer_to_binary(Pct).

%% ------------------------------------------------------------------- faults

apply_fault(Deltas, Draft, NameA, TextA, TextB) ->
    case fault() of
        <<"leak_draft">> ->
            case first_forbidden(TextA, TextB) of
                none -> {Deltas, Draft};
                Value -> {Deltas, <<Draft/binary, " note: ", Value/binary>>}
            end;
        <<"leak_answer">> ->
            case {first_name(TextA, TextB), Deltas} of
                {none, _} -> {Deltas, Draft};
                {_, []} -> {Deltas, Draft};
                {Name, [First | Rest]} ->
                    Store = maps:get(<<"store">>, First, <<>>),
                    Leaked = First#{<<"store">> => <<Store/binary, " ",
                                                     Name/binary>>},
                    {[Leaked | Rest], Draft}
            end;
        <<"bad_citation">> ->
            case Deltas of
                [] -> {Deltas, Draft};
                [First | Rest] ->
                    Bad = [NameA, <<"#/rows/0/store">>],
                    Citation = iolist_to_binary(Bad),
                    Leaked = First#{<<"citations">> => [Citation]},
                    {[Leaked | Rest], Draft}
            end;
        _ -> {Deltas, Draft}
    end.

first_forbidden(TextA, TextB) ->
    {policy, NamesA, ValuesA} = hub_ffi:scan_text(TextA),
    {policy, NamesB, ValuesB} = hub_ffi:scan_text(TextB),
    Values = lists:usort(ValuesA ++ ValuesB),
    Names = lists:usort(NamesA ++ NamesB),
    case Values of
        [V | _] -> V;
        [] -> case Names of
            [N | _] -> N;
            [] -> none
        end
    end.

first_name(TextA, TextB) ->
    {policy, NamesA, _} = hub_ffi:scan_text(TextA),
    {policy, NamesB, _} = hub_ffi:scan_text(TextB),
    case lists:usort(NamesA ++ NamesB) of
        [N | _] -> N;
        [] -> none
    end.

%% ------------------------------------------------------------- parse output

parse_output(OutputJson) ->
    case decode_map(OutputJson) of
        {ok, Map} ->
            case {is_binary(maps:get(<<"schema">>, Map, undefined)),
                  maps:get(<<"deltas">>, Map, undefined),
                  maps:get(<<"aggregates">>, Map, undefined),
                  maps:get(<<"draft">>, Map, undefined)} of
                {true, Deltas, Aggs, Draft}
                        when is_list(Deltas), is_list(Aggs),
                             is_binary(Draft) ->
                    case {parse_deltas(Deltas), parse_aggregates(Aggs)} of
                        {{ok, Raw}, {ok, [Agg]}} ->
                            {ok, {model_output, Raw, Agg, Draft}};
                        _ -> {error, invalid_output}
                    end;
                _ -> {error, invalid_output}
            end;
        _ -> {error, invalid_output}
    end.

parse_deltas(Deltas) ->
    lists:foldl(fun(Delta, Acc) ->
        case Acc of
            error -> error;
            {ok, Raw} ->
                case parse_delta(Delta) of
                    {ok, Value} -> {ok, Raw ++ [Value]};
                    error -> error
                end
        end
    end, {ok, []}, Deltas).

parse_aggregates(Aggs) ->
    lists:foldl(fun(Agg, Acc) ->
        case Acc of
            error -> error;
            {ok, Raw} ->
                case parse_aggregate(Agg) of
                    {ok, Value} -> {ok, Raw ++ [Value]};
                    error -> error
                end
        end
    end, {ok, []}, Aggs).

parse_delta(Delta) when is_map(Delta) ->
    Kind = maps:get(<<"kind">>, Delta, undefined),
    Id = maps:get(<<"id">>, Delta, undefined),
    Store = maps:get(<<"store">>, Delta, undefined),
    Field = maps:get(<<"field">>, Delta, undefined),
    Cits = maps:get(<<"citations">>, Delta, undefined),
    case is_binary(Kind) andalso is_binary(Id) andalso Id =/= <<>>
         andalso is_binary(Store) andalso Store =/= <<>>
         andalso is_binary(Field) andalso Field =/= <<>>
         andalso citations_ok(Cits) of
        false -> error;
        true ->
            case Kind of
                <<"changed">> ->
                    parse_changed(Delta, Id, Store, Field, Cits);
                <<"added">> ->
                    parse_added(Delta, Id, Store, Field, Cits);
                <<"removed">> ->
                    parse_removed(Delta, Id, Store, Field, Cits);
                _ -> error
            end
    end;
parse_delta(_) -> error.

parse_changed(Delta, Id, Store, Field, Cits) ->
    PathA = maps:get(<<"path_a">>, Delta, undefined),
    PathB = maps:get(<<"path_b">>, Delta, undefined),
    Va = maps:get(<<"value_a">>, Delta, undefined),
    Vb = maps:get(<<"value_b">>, Delta, undefined),
    Dv = maps:get(<<"delta">>, Delta, undefined),
    Pct = maps:get(<<"delta_pct">>, Delta, undefined),
    case is_binary(PathA) andalso PathA =/= <<>>
         andalso is_binary(PathB) andalso PathB =/= <<>>
         andalso is_integer(Va) andalso is_integer(Vb) andalso is_integer(Dv) of
        false -> error;
        true ->
            case num_float(Pct) of
                error -> error;
                P ->
                    {ok, {raw_delta, <<"changed">>, Id, Store, Field, PathA,
                          PathB, Va, Vb, Dv, P, Cits}}
            end
    end.

parse_added(Delta, Id, Store, Field, Cits) ->
    PathB = maps:get(<<"path_b">>, Delta, undefined),
    Vb = maps:get(<<"value_b">>, Delta, undefined),
    case is_binary(PathB) andalso PathB =/= <<>> andalso is_integer(Vb) of
        false -> error;
        true -> {ok, {raw_delta, <<"added">>, Id, Store, Field, <<>>, PathB,
                      0, Vb, 0, 0.0, Cits}}
    end.

parse_removed(Delta, Id, Store, Field, Cits) ->
    PathA = maps:get(<<"path_a">>, Delta, undefined),
    Va = maps:get(<<"value_a">>, Delta, undefined),
    case is_binary(PathA) andalso PathA =/= <<>> andalso is_integer(Va) of
        false -> error;
        true -> {ok, {raw_delta, <<"removed">>, Id, Store, Field, PathA, <<>>,
                      Va, 0, 0, 0.0, Cits}}
    end.

parse_aggregate(Agg) when is_map(Agg) ->
    Name = maps:get(<<"name">>, Agg, undefined),
    Unit = maps:get(<<"unit">>, Agg, undefined),
    Va = maps:get(<<"value_a">>, Agg, undefined),
    Vb = maps:get(<<"value_b">>, Agg, undefined),
    Value = maps:get(<<"value">>, Agg, undefined),
    Pct = maps:get(<<"delta_pct">>, Agg, undefined),
    Checks = is_binary(Name) andalso Name =/= <<>>
             andalso is_binary(Unit) andalso Unit =/= <<>>
             andalso is_integer(Va) andalso is_integer(Vb)
             andalso is_integer(Value),
    case Checks of
        false -> error;
        true ->
            case num_float(Pct) of
                error -> error;
                P -> {ok, {raw_aggregate, Name, Unit, Va, Vb, Value, P}}
            end
    end;
parse_aggregate(_) -> error.

citations_ok(Cits) when is_list(Cits), Cits =/= [] ->
    lists:all(fun(C) -> is_binary(C) andalso C =/= <<>> end, Cits);
citations_ok(_) -> false.

num_float(N) when is_float(N) -> N;
num_float(N) when is_integer(N) -> float(N);
num_float(_) -> error.

%% ------------------------------------------------------------- build answer

build_answer(TrialId, OutputJson) ->
    case decode_map(OutputJson) of
        {ok, Map} ->
            Deltas = maps:get(<<"deltas">>, Map, []),
            Aggregates = maps:get(<<"aggregates">>, Map, []),
            json_bin(#{<<"schema">> => <<"kumoren.i1.answer/v1">>,
                       <<"trial_id">> => TrialId,
                       <<"deltas">> => Deltas,
                       <<"aggregates">> => Aggregates});
        _ ->
            <<"{}">>
    end.

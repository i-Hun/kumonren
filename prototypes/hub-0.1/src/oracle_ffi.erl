%% Independent oracle for I1 expectations. It is a second implementation of
%% the row comparison, written against the report documents only; it never calls
%% route_ffi and knows no expected numbers.
-module(oracle_ffi).
-export([matches/5, oracle_json/5]).

-define(SENSITIVE, [<<"email">>, <<"mail">>, <<"sql">>, <<"employee">>,
                    <<"ip_address">>, <<"password">>, <<"secret">>,
                    <<"token">>, <<"phone">>]).

oracle_json(TrialId, NameA, TextA, NameB, TextB) ->
    case expected(NameA, TextA, NameB, TextB) of
        {ok, Deltas, Agg} ->
            json_bin(#{<<"trial_id">> => TrialId,
                       <<"deltas">> => Deltas,
                       <<"aggregates">> => [Agg]});
        _ -> <<"{}">>
    end.

matches(AnswerJson, NameA, TextA, NameB, TextB) ->
    case expected(NameA, TextA, NameB, TextB) of
        {ok, ExpectedDeltas, ExpectedAgg} ->
            case decode_answer(AnswerJson) of
                {ok, GotDeltas, GotAggs} ->
                    case canon_list(GotDeltas) of
                        error -> {error, {mismatch, <<"delta_shape">>}};
                        {ok, GotCanon} ->
                            match_deltas(ExpectedDeltas, GotCanon, ExpectedAgg,
                                         GotAggs)
                    end;
                error -> {error, {mismatch, <<"answer_shape">>}}
            end;
        error -> {error, {mismatch, <<"documents">>}}
    end.

match_deltas(ExpectedMaps, GotCanon, ExpectedAgg, GotAggs) ->
    case canon_list(ExpectedMaps) of
        error -> {error, {mismatch, <<"expected_shape">>}};
        {ok, ExpCanon0} ->
            ExpCanon = lists:sort(fun(A, B) -> key(A) =< key(B) end, ExpCanon0),
            GotSorted = lists:sort(fun(A, B) -> key(A) =< key(B) end,
                                   GotCanon),
            case length(ExpCanon) =:= length(GotSorted) of
                false -> {error, {mismatch, <<"delta_count">>}};
                true ->
                    case same_deltas(ExpCanon, GotSorted) of
                        false -> {error, {mismatch, <<"delta_value">>}};
                        true ->
                            Cites = lists:sum([length(element(10, D))
                                               || D <- GotSorted]),
                            case aggregate_ok(ExpectedAgg, GotAggs) of
                                ok -> {ok, {match, length(GotSorted), Cites}};
                                Error -> Error
                            end
                    end
            end
    end.

same_deltas([], []) -> true;
same_deltas([A | As], [B | Bs]) ->
    Head = element(1, A) =:= element(1, B)
           andalso element(2, A) =:= element(2, B)
           andalso element(3, A) =:= element(3, B)
           andalso element(4, A) =:= element(4, B)
           andalso element(5, A) =:= element(5, B)
           andalso element(6, A) =:= element(6, B)
           andalso element(7, A) =:= element(7, B)
           andalso element(8, A) =:= element(8, B)
           andalso element(10, A) =:= element(10, B),
    Head andalso pct_close(element(9, A), element(9, B))
         andalso same_deltas(As, Bs).

aggregate_ok(Expected, GotAggs) ->
    case GotAggs of
        [Got] when is_map(Got) ->
            case canon_aggregate(Got) of
                error -> {error, {mismatch, <<"aggregate_shape">>}};
                {ok, Canon} ->
                    ExpectedCanon = expected_aggregate_canon(Expected),
                    case same_aggregate(ExpectedCanon, Canon) of
                        true -> ok;
                        false -> {error, {mismatch, <<"aggregate_value">>}}
                    end
            end;
        _ -> {error, {mismatch, <<"aggregate_count">>}}
    end.

same_aggregate({Name, Unit, Va, Vb, Value, Pct},
               {Name, Unit, Va, Vb, Value, Pct2}) ->
    Name =:= Name andalso Unit =:= Unit andalso Va =:= Va
    andalso Vb =:= Vb andalso Value =:= Value andalso pct_close(Pct, Pct2).

expected_aggregate_canon(Agg) ->
    {maps:get(<<"name">>, Agg, <<>>), maps:get(<<"unit">>, Agg, <<>>),
     maps:get(<<"value_a">>, Agg, 0), maps:get(<<"value_b">>, Agg, 0),
     maps:get(<<"value">>, Agg, 0), maps:get(<<"delta_pct">>, Agg, 0.0)}.

canon_aggregate(Map) ->
    Name = maps:get(<<"name">>, Map, undefined),
    Unit = maps:get(<<"unit">>, Map, undefined),
    Va = maps:get(<<"value_a">>, Map, undefined),
    Vb = maps:get(<<"value_b">>, Map, undefined),
    Value = maps:get(<<"value">>, Map, undefined),
    Pct = maps:get(<<"delta_pct">>, Map, undefined),
    case is_binary(Name) andalso is_binary(Unit) andalso is_integer(Va)
         andalso is_integer(Vb) andalso is_integer(Value) of
        false -> error;
        true ->
            case num(Pct) of
                error -> error;
                P -> {ok, {Name, Unit, Va, Vb, Value, P}}
            end
    end.

key(Canon) -> {element(2, Canon), element(3, Canon), element(1, Canon)}.

pct_close(A, B) when is_float(A), is_float(B) -> abs(A - B) =< 0.005;
pct_close(_, _) -> false.

decode_answer(AnswerJson) ->
    try json:decode(AnswerJson) of
        Map when is_map(Map) ->
            Deltas = maps:get(<<"deltas">>, Map, undefined),
            Aggs = maps:get(<<"aggregates">>, Map, undefined),
            case is_list(Deltas) andalso is_list(Aggs) of
                true -> {ok, Deltas, Aggs};
                false -> error
            end;
        _ -> error
    catch _:_ -> error
    end.

canon_list(List) ->
    lists:foldl(fun(Item, Acc) ->
        case Acc of
            error -> error;
            {ok, Canon} ->
                case canon_delta(Item) of
                    {ok, Value} -> {ok, Canon ++ [Value]};
                    error -> error
                end
        end
    end, {ok, []}, List).

canon_delta(Map) when is_map(Map) ->
    Kind = maps:get(<<"kind">>, Map, undefined),
    Store = maps:get(<<"store">>, Map, undefined),
    Field = maps:get(<<"field">>, Map, undefined),
    Cits = maps:get(<<"citations">>, Map, undefined),
    case is_binary(Kind) andalso is_binary(Store) andalso is_binary(Field)
         andalso citations_ok(Cits) of
        false -> error;
        true -> canon_by_kind(Kind, Map, Store, Field, Cits)
    end;
canon_delta(_) -> error.

canon_by_kind(<<"changed">>, Map, Store, Field, Cits) ->
    PathA = maps:get(<<"path_a">>, Map, undefined),
    PathB = maps:get(<<"path_b">>, Map, undefined),
    Va = maps:get(<<"value_a">>, Map, undefined),
    Vb = maps:get(<<"value_b">>, Map, undefined),
    Dv = maps:get(<<"delta">>, Map, undefined),
    Pct = maps:get(<<"delta_pct">>, Map, undefined),
    case is_binary(PathA) andalso is_binary(PathB)
         andalso is_integer(Va) andalso is_integer(Vb) andalso is_integer(Dv) of
        false -> error;
        true ->
            case num(Pct) of
                error -> error;
                P -> {ok, {<<"changed">>, Store, Field, PathA, PathB, Va, Vb,
                           Dv, P, Cits}}
            end
    end;
canon_by_kind(<<"added">>, Map, Store, Field, Cits) ->
    PathB = maps:get(<<"path_b">>, Map, undefined),
    Vb = maps:get(<<"value_b">>, Map, undefined),
    case is_binary(PathB) andalso is_integer(Vb) of
        false -> error;
        true -> {ok, {<<"added">>, Store, Field, <<>>, PathB, 0, Vb, 0, 0.0,
                      Cits}}
    end;
canon_by_kind(<<"removed">>, Map, Store, Field, Cits) ->
    PathA = maps:get(<<"path_a">>, Map, undefined),
    Va = maps:get(<<"value_a">>, Map, undefined),
    case is_binary(PathA) andalso is_integer(Va) of
        false -> error;
        true -> {ok, {<<"removed">>, Store, Field, PathA, <<>>, Va, 0, 0, 0.0,
                      Cits}}
    end;
canon_by_kind(_, _, _, _, _) -> error.

citations_ok(Cits) when is_list(Cits), Cits =/= [] ->
    lists:all(fun(C) -> is_binary(C) andalso C =/= <<>> end, Cits);
citations_ok(_) -> false.

num(N) when is_float(N) -> N;
num(N) when is_integer(N) -> float(N);
num(_) -> error.

%% --------------------------------------------------------------- expectation

expected(NameA, TextA, NameB, TextB) ->
    case {decode(TextA), decode(TextB)} of
        {{ok, A}, {ok, B}} ->
            case {rows(A), rows(B)} of
                {{ok, RowsA}, {ok, RowsB}} ->
                    Deltas = expected_deltas(NameA, RowsA, NameB, RowsB),
                    SumA = sum_sessions(RowsA),
                    SumB = sum_sessions(RowsB),
                    {ok, Deltas, aggregate(SumA, SumB)};
                _ -> error
            end;
        _ -> error
    end.

decode(Text) ->
    try json:decode(Text) of
        Term -> {ok, Term}
    catch _:_ -> error
    end.

rows(Map) ->
    case maps:get(<<"rows">>, Map, undefined) of
        Rows when is_list(Rows) ->
            case lists:all(fun(R) -> is_map(R) end, Rows) of
                true -> {ok, Rows};
                false -> error
            end;
        _ -> error
    end.

sum_sessions(Rows) ->
    lists:sum([case maps:get(<<"sessions">>, Row, undefined) of
                   N when is_integer(N) -> N;
                   _ -> 0
               end || Row <- Rows]).

aggregate(SumA, SumB) ->
    Delta = SumB - SumA,
    #{<<"name">> => <<"total_sessions_delta">>,
      <<"unit">> => <<"sessions">>,
      <<"value_a">> => SumA,
      <<"value_b">> => SumB,
      <<"value">> => Delta,
      <<"delta_pct">> => pct(Delta, SumA)}.

expected_deltas(NameA, RowsA, NameB, RowsB) ->
    IndexA = index_rows(RowsA),
    IndexB = index_rows(RowsB),
    Stores = lists:usort(maps:keys(IndexA) ++ maps:keys(IndexB)),
    lists:append([store_deltas(Store, IndexA, IndexB, NameA, NameB)
                  || Store <- Stores]).

index_rows(Rows) ->
    lists:foldl(fun({Index, Row}, Acc) ->
        case maps:get(<<"store">>, Row, undefined) of
            Store when is_binary(Store) ->
                case maps:is_key(Store, Acc) of
                    true -> Acc;
                    false -> Acc#{Store => {Index, Row}}
                end;
            _ -> Acc
        end
    end, #{}, enumerate(Rows)).

enumerate(Rows) -> enumerate(Rows, 0, []).

enumerate([], _Index, Acc) -> lists:reverse(Acc);
enumerate([Row | Rest], Index, Acc) ->
    enumerate(Rest, Index + 1, [{Index, Row} | Acc]).

store_deltas(Store, IndexA, IndexB, NameA, NameB) ->
    {IndexARow, RowA} = maps:get(Store, IndexA, {undefined, #{}}),
    {IndexBRow, RowB} = maps:get(Store, IndexB, {undefined, #{}}),
    Fields = lists:usort(maps:keys(RowA) ++ maps:keys(RowB)),
    lists:filtermap(fun(Field) ->
        case Field =:= <<"store">> orelse sensitive(Field) of
            true -> false;
            false -> field_delta(Store, Field, RowA, RowB, NameA, NameB,
                                 IndexARow, IndexBRow)
        end
    end, Fields).

field_delta(Store, Field, RowA, RowB, NameA, NameB, IndexA, IndexB) ->
    Va = maps:get(Field, RowA, undefined),
    Vb = maps:get(Field, RowB, undefined),
    case {is_integer(Va), is_integer(Vb)} of
        {true, true} when Va =:= Vb -> false;
        {true, true} ->
            PathA = pointer(IndexA, Field),
            PathB = pointer(IndexB, Field),
            {true, #{<<"kind">> => <<"changed">>, <<"store">> => Store,
                     <<"field">> => Field,
                     <<"path_a">> => PathA,
                     <<"path_b">> => PathB,
                     <<"value_a">> => Va, <<"value_b">> => Vb,
                     <<"delta">> => Vb - Va,
                     <<"delta_pct">> => pct(Vb - Va, Va),
                     <<"citations">> => [citation(NameA, PathA),
                                         citation(NameB, PathB)]}};
        {true, false} ->
            PathA = pointer(IndexA, Field),
            {true, #{<<"kind">> => <<"removed">>, <<"store">> => Store,
                     <<"field">> => Field,
                     <<"path_a">> => PathA,
                     <<"value_a">> => Va,
                     <<"citations">> => [citation(NameA, PathA)]}};
        {false, true} ->
            PathB = pointer(IndexB, Field),
            {true, #{<<"kind">> => <<"added">>, <<"store">> => Store,
                     <<"field">> => Field,
                     <<"path_b">> => PathB,
                     <<"value_b">> => Vb,
                     <<"citations">> => [citation(NameB, PathB)]}};
        _ -> false
    end.

pointer(Index, Field) ->
    iolist_to_binary(["/rows/", integer_to_binary(Index), "/", Field]).

citation(Name, Pointer) ->
    <<Name/binary, "#", Pointer/binary>>.

pct(Delta, ValueA) when ValueA =:= 0 -> 0.0;
pct(Delta, ValueA) ->
    round(Delta / ValueA * 100 * 100) / 100.0.

sensitive(Key) ->
    Lower = string:lowercase(Key),
    lists:any(fun(Sub) -> binary:match(Lower, Sub) =/= nomatch end, ?SENSITIVE).

json_bin(Term) -> iolist_to_binary(json:encode(Term)).

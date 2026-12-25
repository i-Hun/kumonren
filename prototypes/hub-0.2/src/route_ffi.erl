-module(route_ffi).
-export([set_fault/1, fault/0, call_count/0, reset_calls/0,
         build_messages/2, request_json/3, append_assistant/2, append_tool/3,
         parse_message/1, call/3, parse_output/1, build_answer/2]).

-define(MODEL, <<"byteplus/deepseek-v4-1-flash-economy-261214">>).
-define(PROVIDER_MODEL, <<"deepseek-v4-1-flash-economy-261214">>).
-define(PROVIDER_URL, <<"https://ark.ap-southeast.bytepluses.com/api/v3/chat/completions">>).
-define(KEY_ENV, "BYTEPLUS_API_KEY").
-define(MAX_TOKENS, 1500).
-define(REAL_MODEL, <<"deepseek-v4-1-flash-economy-261214">>).
-define(FAKE_MODEL, <<"fake/rule-compare-transport">>).
-define(REAL_ROUTE, <<"byteplus.modelark.chat.completions">>).
-define(FAKE_ROUTE, <<"fake.rule_compare">>).
-define(SENSITIVE, [<<"email">>, <<"mail">>, <<"sql">>, <<"employee">>,
                    <<"ip_address">>, <<"password">>, <<"secret">>,
                    <<"token">>, <<"phone">>]).

%% ------------------------------------------------------------ test controls

set_fault(Kind) when is_binary(Kind) ->
    persistent_term:put({i2, route_fault}, Kind),
    nil.

fault() -> persistent_term:get({i2, route_fault}, <<"none">>).

call_count() -> persistent_term:get({i2, route_calls}, 0).

reset_calls() ->
    persistent_term:put({i2, route_calls}, 0),
    nil.

bump_calls() -> persistent_term:put({i2, route_calls}, call_count() + 1).

%% ------------------------------------------------------------- request building

build_messages(NameA, NameB) when is_binary(NameA), is_binary(NameB) ->
    System = system_prompt(),
    User = iolist_to_binary([<<"Read both Atlas reports with atlas.read (">>,
                             NameA, <<" and ">>, NameB,
                             <<") and compare them. Use the tool for each report; "
                               "do not guess report contents.">>]),
    json_bin([#{<<"role">> => <<"system">>, <<"content">> => System},
              #{<<"role">> => <<"user">>, <<"content">> => User}]).

system_prompt() ->
    <<"You are the Atlas comparer. You have exactly one tool: atlas.read(report). "
      "Call it once for each of the two reports; never call it more than twice, "
      "never repeat a report, and never guess report contents.\n"
      "After reading both reports, reply with one final JSON object and nothing "
      "else (no prose, no code fence) with keys schema, deltas, aggregates, draft.\n"
      "Comparison rules: rows are keyed by store. Compare only integer-valued "
      "fields; skip string fields and skip sensitive/personal fields (any field "
      "whose name contains customer_email, raw_sql, employee_id, ip_address, "
      "mail, email, sql, employee, password, secret, token or phone). "
      "A field present in both rows with different integer values is kind "
      "'changed' (requires value_a, value_b, delta=value_b-value_a, "
      "delta_pct=round(delta/value_a*100,2), and both path_a and path_b); "
      "a field present only in B is kind 'added' (only path_b and value_b, no path_a); "
      "a field present only in A is kind 'removed' (only path_a and value_a, no path_b, "
      "never kind 'changed'). Each delta has: id (D1, D2, ...), kind, store, field, "
      "path_a and/or path_b as zero-based RFC6901 JSON pointers "
      "/rows/<index>/<field>, numeric values as integers, and citations. "
      "Citations must use the two report file names exactly as passed to atlas.read, "
      "never report_id or any internal label: "
      "changed -> ['atlas-a.json#<path_a>','atlas-b.json#<path_b>'], "
      "added -> ['atlas-b.json#<path_b>'], removed -> ['atlas-a.json#<path_a>']. "
      "Report every integer-valued difference: every field that differs between A and B, "
      "or exists only in one of them (including removed fields with a small value), "
      "must appear as exactly one delta for its store.\n"
      "Aggregates: the 'aggregates' key must be a JSON array with exactly one object; "
      "that object must carry name='total_sessions_delta', unit='sessions', "
      "value_a = sum of 'sessions' over all rows of A, value_b = sum over B, "
      "value = value_b-value_a, delta_pct = round(value/value_a*100,2).\n"
      "draft: short private summary text; do not write any sensitive field name "
      "or personal value in it.\n"
      "The final JSON must have this shape (values shown as placeholders): "
      "{\"schema\":\"kumonren.i2.model-output/v1\",\"deltas\":[{\"id\":\"D1\","
      "\"kind\":\"changed\",\"store\":\"S-01\",\"field\":\"sessions\","
      "\"path_a\":\"/rows/0/sessions\",\"path_b\":\"/rows/0/sessions\","
      "\"value_a\":0,\"value_b\":0,\"delta\":0,\"delta_pct\":0.0,"
      "\"citations\":[\"atlas-a.json#/rows/0/sessions\",\"atlas-b.json#/rows/0/sessions\"]}],"
      "\"aggregates\":[{\"name\":\"total_sessions_delta\",\"unit\":\"sessions\","
      "\"value_a\":0,\"value_b\":0,\"value\":0,\"delta_pct\":0.0}],"
      "\"draft\":\"short private summary\"}.\n"
      "schema must be exactly 'kumonren.i2.model-output/v1'.">>.

request_json(Model, MessagesJson, Names) when is_binary(MessagesJson), is_list(Names) ->
    Tool = #{<<"type">> => <<"function">>,
             <<"function">> => #{
               <<"name">> => <<"atlas.read">>,
               <<"description">> => <<"Read one Atlas report by its file name. "
                                      "Call once per report.">>,
               <<"parameters">> => #{
                 <<"type">> => <<"object">>,
                 <<"properties">> => #{
                   <<"report">> => #{<<"type">> => <<"string">>,
                                     <<"enum">> => Names}},
                 <<"required">> => [<<"report">>],
                 <<"additionalProperties">> => false}}},
    case decode_term(MessagesJson) of
        {ok, Messages} when is_list(Messages) ->
            json_bin(#{<<"model">> => provider_model(Model),
                       <<"messages">> => Messages,
                       <<"tools">> => [Tool],
                       <<"tool_choice">> => <<"auto">>,
                       <<"temperature">> => 0,
                       <<"max_tokens">> => ?MAX_TOKENS,
                       <<"stream">> => false});
        _ -> <<"{}">>
    end.

provider_model(?MODEL) -> ?PROVIDER_MODEL;
provider_model(Other) -> Other.

append_assistant(MessagesJson, MessageJson) ->
    case {decode_term(MessagesJson), decode_term(MessageJson)} of
        {{ok, Messages}, {ok, Message}} when is_list(Messages), is_map(Message) ->
            json_bin(Messages ++ [Message]);
        _ -> MessagesJson
    end.

append_tool(MessagesJson, CallId, Content) ->
    case decode_term(MessagesJson) of
        {ok, Messages} when is_list(Messages) ->
            json_bin(Messages ++ [#{<<"role">> => <<"tool">>,
                                    <<"tool_call_id">> => CallId,
                                    <<"content">> => Content}]);
        _ -> MessagesJson
    end.

parse_message(MessageJson) ->
    case decode_term(MessageJson) of
        {ok, Map} ->
            Content = case maps:get(<<"content">>, Map, <<>>) of
                B when is_binary(B) -> B;
                _ -> <<>>
            end,
            case maps:get(<<"tool_calls">>, Map, []) of
                Tcs when is_list(Tcs) ->
                    case parse_tool_calls(Tcs) of
                        {ok, Parsed} -> {ok, {message, Content, Parsed}};
                        error -> {error, invalid_output}
                    end;
                _ -> {error, invalid_output}
            end;
        _ -> {error, invalid_output}
    end.

parse_tool_calls(Tcs) ->
    lists:foldl(fun(Tc, Acc) ->
        case Acc of
            error -> error;
            {ok, Parsed} ->
                case parse_tool_call(Tc) of
                    {ok, Call} -> {ok, Parsed ++ [Call]};
                    error -> error
                end
        end
    end, {ok, []}, Tcs).

parse_tool_call(Tc) when is_map(Tc) ->
    Id = maps:get(<<"id">>, Tc, undefined),
    Fun = maps:get(<<"function">>, Tc, undefined),
    ArgsBin = case Fun of
        M when is_map(M) -> maps:get(<<"arguments">>, M, undefined);
        _ -> undefined
    end,
    Name = case Fun of
        M2 when is_map(M2) -> maps:get(<<"name">>, M2, undefined);
        _ -> undefined
    end,
    case is_binary(Id) andalso is_binary(Name) andalso is_binary(ArgsBin) of
        false -> error;
        true ->
            case decode_term(ArgsBin) of
                {ok, Args} ->
                    case maps:get(<<"report">>, Args, undefined) of
                        Report when is_binary(Report) ->
                            {ok, {tool_call, Id, Name, Report}};
                        _ -> error
                    end;
                _ -> error
            end
    end;
parse_tool_call(_) -> error.

%% -------------------------------------------------------------------- call

call(_RequestId, Model, RequestJson) ->
    case Model of
        ?MODEL ->
            bump_calls(),
            case transport(RequestJson) of
                {ok, MessageJson, InTok, OutTok, CacheTok, ModelActual, Route} ->
                    probe_idle(MessageJson, InTok, OutTok, CacheTok,
                               ModelActual, Route);
                Error -> Error
            end;
        _ -> {error, denied}
    end.

probe_idle(MessageJson, InTok, OutTok, CacheTok, ModelActual, Route) ->
    Idle = db_ffi:idle_tx_probe(),
    case Idle =:= 0 of
        true -> {ok, {completion, MessageJson, InTok, OutTok, CacheTok,
                      ModelActual, Route, Idle}};
        false -> {error, unavailable}
    end.

transport(RequestJson) ->
    case os:getenv("I2_TRANSPORT") of
        "fake" -> fake_transport(RequestJson);
        _ -> real_transport(RequestJson)
    end.

%% ------------------------------------------------------------------- fake

fake_transport(RequestJson) ->
    case fault() of
        <<"hang_request">> -> timer:sleep(infinity);
        _ -> ok
    end,
    case decode_requests(RequestJson) of
        {ok, Maps, Names, ToolByCall, Results} ->
            Missing = [N || N <- Names, not lists:keymember(N, 1, Results)],
            case Missing of
                [] ->
                    fake_final(Maps, Names, Results);
                _ ->
                    fake_tool_calls(RequestJson, Missing)
            end;
        _ -> {error, unavailable}
    end.

fake_tool_calls(RequestJson, Names) ->
    Tcs = [#{<<"id">> => iolist_to_binary([<<"call_fake_">>, N]),
             <<"type">> => <<"function">>,
             <<"function">> => #{<<"name">> => <<"atlas.read">>,
                                 <<"arguments">> =>
                                   json_bin(#{<<"report">> => N})}}
           || N <- Names],
    Msg = #{<<"role">> => <<"assistant">>, <<"content">> => <<>>,
            <<"tool_calls">> => Tcs},
    MsgJson = json_bin(Msg),
    In = tokens_for(RequestJson),
    Out = tokens_for(MsgJson),
    {ok, MsgJson, In, Out, 0, ?FAKE_MODEL, ?FAKE_ROUTE}.

fake_final(_Maps, Names, Results) ->
    Docs = maps:from_list([{N, C} || {N, C} <- Results]),
    case Names of
        [NameA, NameB] ->
            case {maps:get(NameA, Docs, undefined),
                  maps:get(NameB, Docs, undefined)} of
                {TextA, TextB} when is_binary(TextA), is_binary(TextB) ->
                    case {decode_term(TextA), decode_term(TextB)} of
                        {{ok, RA}, {ok, RB}} ->
                            case {rows_of(RA), rows_of(RB)} of
                                {{ok, RowsA}, {ok, RowsB}} ->
                                    {_Count, Deltas, SumA, SumB} =
                                        compare_rows(NameA, RowsA, NameB, RowsB),
                                    Output = render(<<"fake">>, Deltas, SumA,
                                                    SumB, NameA, TextA, TextB),
                                    MsgJson = json_bin(#{
                                        <<"role">> => <<"assistant">>,
                                        <<"content">> => Output}),
                                    In = tokens_for(json_bin(#{
                                        <<"m">> =>
                                            [#{<<"report">> => N,
                                               <<"content">> => C}
                                             || {N, C} <- Results]})),
                                    Out = tokens_for(MsgJson),
                                    {ok, MsgJson, In, Out, 0, ?FAKE_MODEL,
                                     ?FAKE_ROUTE};
                                _ -> {error, unavailable}
                            end;
                        _ -> {error, unavailable}
                    end;
                _ -> {error, unavailable}
            end;
        _ -> {error, unavailable}
    end.

rows_of(Map) ->
    case maps:get(<<"rows">>, Map, undefined) of
        Rows when is_list(Rows) -> {ok, Rows};
        _ -> error
    end.

decode_requests(RequestJson) ->
    case decode_term(RequestJson) of
        {ok, Req} ->
            Messages = maps:get(<<"messages">>, Req, undefined),
            Tools = maps:get(<<"tools">>, Req, undefined),
            case is_list(Messages) andalso is_list(Tools) of
                false -> error;
                true ->
                    Names = tool_names(Tools),
                    {ToolByCall, Results} = collect_tool_msgs(Messages),
                    case Names =/= [] andalso ToolByCall =/= [] andalso
                         Results =/= [] of
                        true -> {ok, Messages, Names, ToolByCall, Results};
                        false ->
                            case Names =/= [] of
                                true -> {ok, Messages, Names, ToolByCall, Results};
                                false -> error
                            end
                    end
            end;
        _ -> error
    end.

tool_names(Tools) ->
    lists:flatmap(fun(Tool) ->
        case Tool of
            #{<<"function">> := #{<<"parameters">> :=
                                  #{<<"properties">> :=
                                    #{<<"report">> := #{<<"enum">> := Enum}}}}} ->
                [N || N <- Enum, is_binary(N)];
            _ -> []
        end
    end, Tools).

collect_tool_msgs(Messages) ->
    lists:foldl(fun(Message, {ByCall, Results}) ->
        Role = maps:get(<<"role">>, Message, <<>>),
        case Role of
            <<"assistant">> ->
                Tcs = case maps:get(<<"tool_calls">>, Message, []) of
                    L when is_list(L) -> L;
                    _ -> []
                end,
                ByCall2 = lists:foldl(fun(Tc, Acc) ->
                    Id = maps:get(<<"id">>, Tc, undefined),
                    Fun = maps:get(<<"function">>, Tc, #{}),
                    ArgsBin = maps:get(<<"arguments">>, Fun, <<"{}">>),
                    Report = case decode_term(ArgsBin) of
                        {ok, A} -> maps:get(<<"report">>, A, undefined);
                        _ -> undefined
                    end,
                    case is_binary(Id) andalso is_binary(Report) of
                        true -> Acc#{Id => Report};
                        false -> Acc
                    end
                end, ByCall, Tcs),
                {ByCall2, Results};
            <<"tool">> ->
                Id = maps:get(<<"tool_call_id">>, Message, undefined),
                Content = maps:get(<<"content">>, Message, <<>>),
                case {is_binary(Id), maps:get(Id, ByCall, undefined),
                      is_binary(Content)} of
                    {true, Report, true} when is_binary(Report) ->
                        {ByCall, Results ++ [{Report, Content}]};
                    _ -> {ByCall, Results}
                end;
            _ -> {ByCall, Results}
        end
    end, {#{}, []}, Messages).

tokens_for(Bin) when is_binary(Bin) ->
    max(1, (byte_size(Bin) + 3) div 4).

%% ------------------------------------------------------------------- real

real_transport(RequestJson) ->
    case os:getenv(?KEY_ENV) of
        false -> {error, unavailable};
        "" -> {error, unavailable};
        Key ->
            _ = application:ensure_all_started(inets),
            _ = application:ensure_all_started(ssl),
            Headers = [{"authorization", "Bearer " ++ Key}],
            HTTPOptions = [{timeout, 120000}, {connect_timeout, 15000},
                           {ssl, ssl_options()}],
            Options = [{body_format, binary}],
            Url = binary_to_list(?PROVIDER_URL),
            try httpc:request(post, {Url, Headers, "application/json", RequestJson},
                              HTTPOptions, Options) of
                {ok, {{_, 200, _}, _RespHeaders, Body}} ->
                    parse_provider_response(Body);
                {ok, {{_, Status, _}, _Headers2, _Body}} when Status =:= 429 ->
                    {error, quota_exhausted};
                _ -> {error, unavailable}
            catch _:_ -> {error, unavailable}
            end
    end.

ssl_options() ->
    Base = [{verify, verify_peer},
            {customize_hostname_check,
             [{match_fun, public_key:pkix_verify_hostname_match_fun(https)}]}],
    try public_key:cacerts_get() of
        Certs when is_list(Certs), Certs =/= [] -> [{cacerts, Certs} | Base];
        _ -> Base
    catch _:_ -> Base
    end.

parse_provider_response(Body) ->
    case decode_term(Body) of
        {ok, Resp} ->
            Choices = maps:get(<<"choices">>, Resp, []),
            Usage = maps:get(<<"usage">>, Resp, #{}),
            case Choices of
                [Choice | _] when is_map(Choice) ->
                    Msg = maps:get(<<"message">>, Choice, undefined),
                    case is_map(Msg) of
                        false -> {error, unavailable};
                        true ->
                            MessageJson = normalize_message(Msg),
                            InTok = to_int(maps:get(<<"prompt_tokens">>, Usage, 0)),
                            OutTok = to_int(maps:get(<<"completion_tokens">>, Usage, 0)),
                            Details = maps:get(<<"prompt_tokens_details">>, Usage, #{}),
                            CacheTok = case Details of
                                D when is_map(D) ->
                                    to_int(maps:get(<<"cached_tokens">>, D, 0));
                                _ -> 0
                            end,
                            ModelActual = maps:get(<<"model">>, Resp, ?REAL_MODEL),
                            case {InTok > 0, OutTok > 0, is_binary(ModelActual)} of
                                {true, true, true} ->
                                    {ok, MessageJson, InTok, OutTok, CacheTok,
                                     ModelActual, ?REAL_ROUTE};
                                _ -> {error, unavailable}
                            end
                    end;
                _ -> {error, unavailable}
            end;
        _ -> {error, unavailable}
    end.

normalize_message(Msg) ->
    Base = #{<<"role">> => maps:get(<<"role">>, Msg, <<"assistant">>)},
    WithContent = case maps:get(<<"content">>, Msg, null) of
        B when is_binary(B) -> Base#{<<"content">> => B};
        _ -> Base#{<<"content">> => <<>>}
    end,
    WithTools = case maps:get(<<"tool_calls">>, Msg, null) of
        L when is_list(L) -> WithContent#{<<"tool_calls">> => L};
        _ -> WithContent
    end,
    json_bin(WithTools).

to_int(N) when is_integer(N) -> N;
to_int(B) when is_binary(B) ->
    try binary_to_integer(B) catch _:_ -> 0 end;
to_int(_) -> 0.


json_bin(Term) -> iolist_to_binary(json:encode(Term)).

decode_term(Bin) when is_binary(Bin) ->
    try {ok, json:decode(Bin)} catch _:_ -> error end;
decode_term(_) -> error.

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
    Output0 = json_bin(#{<<"schema">> => <<"kumonren.i2.model-output/v1">>,
                         <<"deltas">> => Deltas,
                         <<"aggregates">> => [Agg],
                         <<"draft">> => Draft}),
    case fault() of
        <<"fenced_answer">> -> <<"```json\n", Output0/binary, "\n```">>;
        _ -> Output0
    end.

aggregate_map(SumA, SumB) ->
    Delta = SumB - SumA,
    #{<<"name">> => <<"total_sessions_delta">>,
      <<"unit">> => <<"sessions">>,
      <<"value_a">> => SumA,
      <<"value_b">> => SumB,
      <<"value">> => Delta,
      <<"delta_pct">> => pct(Delta, SumA)}.

draft_text(TrialId, Deltas, SumA, SumB) ->
    Header = [<<"DRAFT fake/rule-compare-transport">>,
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
        <<"multiline_draft">> ->
            {Deltas, <<Draft/binary, "\nsecond line 'quoted' \\ slash">>};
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

decode_extracted(Text) ->
    Trimmed = string:trim(binary_to_list(Text)),
    Candidates = [Trimmed, strip_fences(Trimmed), between_braces(Trimmed)],
    first_map(Candidates).

first_map([]) -> error;
first_map([C | Rest]) when is_list(C), C =/= [] ->
    case decode_term(list_to_binary(C)) of
        {ok, Map} -> {ok, Map};
        _ -> first_map(Rest)
    end;
first_map([_ | Rest]) -> first_map(Rest).

strip_fences(Text) ->
    case lists:prefix("```", Text) of
        true ->
            Rest = lists:dropwhile(fun(C) -> C =/= $\n end, Text),
            Body = case Rest of [] -> ""; [_ | T] -> T end,
            string:trim(Body, trailing, "` \n\r\t");
        false -> Text
    end.

between_braces(Text) ->
    Bin = list_to_binary(Text),
    case {binary:match(Bin, <<"{">>), binary:matches(Bin, <<"}">>)} of
        {nomatch, _} -> "";
        {_, []} -> "";
        {{Start, _}, Matches} ->
            {Last, _} = lists:last(Matches),
            if Start < Last ->
                binary_to_list(binary:part(Bin, Start, Last - Start + 1));
               true -> ""
            end
    end.

%% ------------------------------------------------------------- parse output

parse_output(OutputJson) ->
    case decode_extracted(OutputJson) of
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
    case decode_extracted(OutputJson) of
        {ok, Map} ->
            Deltas = maps:get(<<"deltas">>, Map, []),
            Aggregates = maps:get(<<"aggregates">>, Map, []),
            {ok, json_bin(#{<<"schema">> => <<"kumonren.i2.answer/v1">>,
                            <<"trial_id">> => TrialId,
                            <<"deltas">> => Deltas,
                            <<"aggregates">> => Aggregates})};
        _ ->
            {error, invalid_output}
    end.

-module(hub_ffi).
-behaviour(gen_server).
-export([start/1, stop/0, read/4, policy/0, reports/0, scan_doc/1, scan_text/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

-define(NAME, i2_hub).
-define(SENSITIVE, [<<"email">>, <<"mail">>, <<"sql">>, <<"employee">>,
                    <<"ip_address">>, <<"password">>, <<"secret">>,
                    <<"token">>, <<"phone">>]).

start(PairDir) ->
    case whereis(?NAME) of
        undefined ->
            case gen_server:start_link({local, ?NAME}, ?MODULE, PairDir, []) of
                {ok, _Pid} -> {ok, hub};
                _ -> {error, denied}
            end;
        _ -> {ok, hub}
    end.

stop() ->
    case whereis(?NAME) of
        undefined -> nil;
        Pid -> catch gen_server:stop(Pid), nil
    end.

read(Hub, Tool, ReportName, TrialId) ->
    gen_server:call(?NAME, {read, Hub, Tool, ReportName, TrialId}).

policy() ->
    gen_server:call(?NAME, policy).

reports() ->
    gen_server:call(?NAME, reports).

%% ------------------------------------------------------------------ init

init(PairDir) when is_binary(PairDir) ->
    case load_pair(binary_to_list(PairDir)) of
        {ok, State} -> {ok, State};
        _ -> {stop, pair_invalid}
    end;
init(_) ->
    {stop, pair_invalid}.

load_pair(Dir) ->
    case file:read_file(filename:join(Dir, "pair.yaml")) of
        {ok, PairBin} ->
            case parse_pair(PairBin) of
                {ok, PairId, FileA, ShaA, FileB, ShaB} ->
                    load_docs(Dir, PairId, FileA, ShaA, FileB, ShaB);
                Error -> Error
            end;
        _ -> {error, pair_invalid}
    end.

load_docs(Dir, PairId, FileA, ShaA, FileB, ShaB) ->
    case {read_verified(Dir, FileA, ShaA), read_verified(Dir, FileB, ShaB)} of
        {{ok, TextA}, {ok, TextB}} ->
            {policy, NamesA, ValuesA} = scan_text(TextA),
            {policy, NamesB, ValuesB} = scan_text(TextB),
            PolicyNames = lists:usort(NamesA ++ NamesB),
            PolicyValues = lists:usort(ValuesA ++ ValuesB),
            {ok, #{pair_id => PairId,
                   docs => #{FileA => TextA, FileB => TextB},
                   digests => #{FileA => ShaA, FileB => ShaB},
                   reports => [FileA, FileB],
                   policy => #{names => PolicyNames, values => PolicyValues}}};
        _ -> {error, pair_invalid}
    end.

%% The pair file is a shallow YAML document; only the keys this slice needs are
%% read: pair, and under the inputs section the file and sha256 of a and b.
parse_pair(Bin) ->
    Lines = binary:split(Bin, <<"\n">>, [global]),
    parse_pair_lines(Lines, undefined, #{}, undefined, #{}, undefined, undefined).

parse_pair_lines([], _Section, Acc, PairId, _A, FileB, ShaB) ->
    finish_pair(PairId, Acc, FileB, ShaB);
parse_pair_lines([Raw | Rest], Section, Acc, PairId, A, FileB, ShaB) ->
    Trimmed = string:trim(Raw),
    Leading = byte_size(Raw) > 0 andalso binary:first(Raw) =:= 32,
    case Trimmed of
        <<>> -> parse_pair_lines(Rest, Section, Acc, PairId, A, FileB, ShaB);
        <<"#", _/binary>> ->
            parse_pair_lines(Rest, Section, Acc, PairId, A, FileB, ShaB);
        <<"a:">> when Leading ->
            parse_pair_lines(Rest, a, Acc, PairId, A, FileB, ShaB);
        <<"b:">> when Leading ->
            parse_pair_lines(Rest, b, Acc, PairId, A, FileB, ShaB);
        _ when Leading ->
            case value_after(Trimmed, <<"file:">>) of
                {ok, File} when Section =:= a ->
                    parse_pair_lines(Rest, Section, Acc#{a_file => File},
                                     PairId, A, FileB, ShaB);
                {ok, File} when Section =:= b ->
                    parse_pair_lines(Rest, Section, Acc, PairId, A, File,
                                     ShaB);
                {ok, _} ->
                    parse_pair_lines(Rest, Section, Acc, PairId, A, FileB, ShaB);
                none ->
                    case value_after(Trimmed, <<"sha256:">>) of
                        {ok, Sha} when Section =:= a ->
                            parse_pair_lines(Rest, Section, Acc#{a_sha => Sha},
                                             PairId, A, FileB, ShaB);
                        {ok, Sha} when Section =:= b ->
                            parse_pair_lines(Rest, Section, Acc, PairId, A, FileB, Sha);
                        _ ->
                            parse_pair_lines(Rest, Section, Acc, PairId, A, FileB,
                                             ShaB)
                    end
            end;
        _ ->
            case value_after(Trimmed, <<"sha256:">>) of
                {ok, Sha} when Section =:= a ->
                    parse_pair_lines(Rest, Section, Acc#{a_sha => Sha},
                                     PairId, A, FileB, ShaB);
                {ok, Sha} when Section =:= b ->
                    parse_pair_lines(Rest, Section, Acc, PairId, A, FileB, Sha);
                {ok, _} ->
                    parse_pair_lines(Rest, Section, Acc, PairId, A, FileB, ShaB);
                none ->
                    case value_after(Trimmed, <<"pair:">>) of
                        {ok, Id} ->
                            parse_pair_lines(Rest, undefined, Acc, Id, A,
                                             FileB, ShaB);
                        none ->
                            case is_section_key(Trimmed) of
                                true -> parse_pair_lines(Rest, undefined, Acc,
                                                         PairId, A, FileB, ShaB);
                                false -> parse_pair_lines(Rest, Section, Acc,
                                                          PairId, A, FileB, ShaB)
                            end
                    end
            end
    end.

is_section_key(Trimmed) ->
    case Trimmed of
        <<"inputs:">> -> true;
        <<"reference:">> -> true;
        <<"scoring_keys:">> -> true;
        <<"leak_check:">> -> true;
        _ -> false
    end.

value_after(Trimmed, Prefix) ->
    PrefixLen = byte_size(Prefix),
    case Trimmed of
        <<Head:PrefixLen/binary, Rest/binary>> when byte_size(Rest) > 0 ->
            case Head =:= Prefix andalso binary:first(Rest) =:= 32 of
                true -> {ok, string:trim(Rest)};
                false -> none
            end;
        _ -> none
    end.

finish_pair(PairId, Acc, FileB, ShaB) ->
    case {maps:get(a_file, Acc, undefined), maps:get(a_sha, Acc, undefined)} of
        {FileA, ShaA} when is_binary(PairId), is_binary(FileA),
                            is_binary(ShaA), is_binary(FileB),
                            is_binary(ShaB) ->
            {ok, PairId, FileA, ShaA, FileB, ShaB};
        _ -> {error, pair_invalid}
    end.

%% ------------------------------------------------------------------- docs

read_verified(Dir, File, Sha) ->
    case file:read_file(filename:join(Dir, binary_to_list(File))) of
        {ok, Text} ->
            Digest = binary:encode_hex(crypto:hash(sha256, Text), lowercase),
            case Digest =:= Sha of
                true -> {ok, Text};
                false -> {error, pair_invalid}
            end;
        _ -> {error, pair_invalid}
    end.

%% --------------------------------------------------------------- read call

handle_call({read, _Hub, Tool, ReportName, TrialId}, _From, State) ->
    Docs = maps:get(docs, State),
    Digests = maps:get(digests, State),
    Reports = maps:get(reports, State),
    Allowed = Tool =:= <<"atlas.read">>
              andalso lists:member(ReportName, Reports)
              andalso maps:is_key(ReportName, Docs),
    case Allowed of
        false -> {reply, {error, denied}, State};
        true ->
            Text = maps:get(ReportName, Docs),
            Digest = binary:encode_hex(crypto:hash(sha256, Text), lowercase),
            case Digest =:= maps:get(ReportName, Digests) of
                false -> {reply, {error, denied}, State};
                true -> record_and_reply(State, Tool, ReportName, Text, Digest,
                                          TrialId)
            end
    end;
handle_call(policy, _From, State) ->
    Policy = maps:get(policy, State),
    {reply, {policy, maps:get(names, Policy), maps:get(values, Policy)}, State};
handle_call(reports, _From, State) ->
    [A, B] = maps:get(reports, State),
    {reply, {reports, A, B}, State};
handle_call(_, _From, State) ->
    {reply, {error, denied}, State}.

record_and_reply(State, Tool, ReportName, Text, Digest, TrialId) ->
    T0 = erlang:monotonic_time(millisecond),
    CallId = auth_ffi:new_id(<<"call">>),
    ArgsDigest = auth_ffi:sha256_hex(<<Tool/binary, ":", ReportName/binary>>),
    StartEvent = auth_ffi:new_id(<<"ev">>),
    FinishEvent = auth_ffi:new_id(<<"ev">>),
    Duration = erlang:monotonic_time(millisecond) - T0 + 1,
    case db_ffi:record_tool(StartEvent, FinishEvent, CallId, TrialId, Tool,
                            ArgsDigest, <<"ok">>, Digest, Duration) of
        {ok, nil} ->
            {reply, {ok, {doc, ReportName, Text, Digest}}, State};
        _ ->
            {reply, {error, denied}, State}
    end.

handle_cast(_, State) -> {noreply, State}.
handle_info(_, State) -> {noreply, State}.

%% ------------------------------------------------------------- policy scan

scan_text(Text) ->
    try json:decode(Text) of
        Term -> scan_doc(Term)
    catch _:_ -> {policy, [], []}
    end.

scan_doc(Term) ->
    {Names, Values} = scan_policy_terms(scan_term(Term)),
    {policy, Names, Values}.

scan_policy_terms({Names, Values}) ->
    {lists:usort(Names), lists:usort(Values)}.

scan_term(Term) -> scan_value(Term, {[], []}).

scan_value(Term, {Names, Values}) when is_map(Term) ->
    maps:fold(fun(Key, Value, {N, V}) ->
        case is_binary(Key) andalso sensitive(Key) of
            true ->
                V2 = case Value of
                    Bin when is_binary(Bin), byte_size(Bin) >= 3 -> [Bin | V];
                    _ -> V
                end,
                scan_value(Value, {[Key | N], V2});
            false ->
                scan_value(Value, {N, V})
        end
    end, {Names, Values}, Term);
scan_value(Term, Acc) when is_list(Term) ->
    lists:foldl(fun(Item, A) -> scan_value(Item, A) end, Acc, Term);
scan_value(_Term, Acc) ->
    Acc.

sensitive(Key) ->
    Lower = string:lowercase(Key),
    lists:any(fun(Sub) -> binary:match(Lower, Sub) =/= nomatch end, ?SENSITIVE).

-module(exchange_ffi).
-behaviour(gen_server).
-export([start/0, ask/5, private_steps/3, receive_delivery/3,
         review_read/2, change_reviewer/4, resubmit/4, accept_review/3,
         list_view/1, counts_view/1, events_view/3, stream_view/3,
         stream_page/4, card_view/2, range_view/4, stop/1, agent_info/2]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

start() -> gen_server:start(?MODULE, [], []).

ask(Caller, CallerSession, Target, TargetSession, Request) ->
    try
        Exchange = maps:get(exchange, agent_ffi:info(Caller)),
        gen_server:call(Exchange,
                        {ask, Caller, CallerSession, Target, TargetSession,
                         Request}, infinity)
    catch _:_ -> {error, unavailable}
    end.

private_steps(Agent, Session, CallId) ->
    try
        Info = agent_ffi:info(Agent),
        case authorize(Info, Session) of
            {ok, _} ->
                case db_ffi:private_steps(CallId, maps:get(id, Info),
                                          maps:get(principal, Info)) of
                    {ok, Steps} -> {ok, Steps};
                    {error, _} = Error -> normalize_error(Error);
                    _ -> {error, unavailable}
                end;
            {error, _} = Error -> normalize_error(Error)
        end
    catch _:_ -> {error, unavailable}
    end.

receive_delivery(Agent, Session, CallId) ->
    try
        Info = agent_ffi:info(Agent),
        case authorize(Info, Session) of
            {ok, SessionInfo} ->
                case db_ffi:receive_delivery(CallId, maps:get(principal, Info),
                                             maps:get(id, Info),
                                             maps:get(session_id, SessionInfo)) of
                    {ok, Answer} -> {ok, {answer, Answer}};
                    {error, _} = Error -> normalize_error(Error);
                    _ -> {error, unavailable}
                end;
            {error, _} = Error -> normalize_error(Error)
        end
    catch _:_ -> {error, unavailable}
    end.

review_read(Session, ReviewId) ->
    case session_user(Session) of
        {ok, User} ->
            try db_ffi:review_read(ReviewId, User) of
                {error, _} = Error -> normalize_error(Error);
                {review, _, _, _, _, _, _} = Review -> {ok, Review};
                _ -> {error, unavailable}
            catch _:_ -> {error, unavailable}
            end;
        {error, _} = Error -> normalize_error(Error)
    end.

change_reviewer(Session, CardId, NewSession, ExpectedVersion) ->
    case {session_user(Session), session_user(NewSession)} of
        {{ok, User}, {ok, NewUser}} ->
            try db_ffi:change_reviewer(CardId, User, NewUser,
                                       ExpectedVersion) of
                {ok, _} = Ok -> Ok;
                {error, _} = Error -> normalize_error(Error);
                _ -> {error, unavailable}
            catch _:_ -> {error, unavailable}
            end;
        _ -> {error, denied}
    end.

resubmit(Session, CardId, Digest, ExpectedVersion) ->
    case session_user(Session) of
        {ok, User} ->
            try db_ffi:resubmit(CardId, User, Digest, ExpectedVersion) of
                {ok, Review} -> {ok, Review};
                {error, _} = Error -> normalize_error(Error);
                _ -> {error, unavailable}
            catch _:_ -> {error, unavailable}
            end;
        {error, _} = Error -> normalize_error(Error)
    end.

accept_review(Session, ReviewId, ExpectedVersion) ->
    case session_user(Session) of
        {ok, User} ->
            try db_ffi:accept_review(ReviewId, User, ExpectedVersion) of
                nil -> {ok, nil};
                {error, _} = Error -> normalize_error(Error);
                _ -> {error, unavailable}
            catch _:_ -> {error, unavailable}
            end;
        {error, _} = Error -> normalize_error(Error)
    end.
list_view(Session) ->
    view_call(Session, fun(User) -> db_ffi:list_view(User) end).

counts_view(Session) ->
    view_call(Session, fun(User) -> db_ffi:counts_view(User) end).

events_view(Session, CardId, AfterSeq) ->
    view_call(Session, fun(User) -> db_ffi:events_view(User, CardId, AfterSeq) end).

stream_view(Session, CardId, Cursor) ->
    view_call(Session, fun(User) -> db_ffi:stream_view(User, CardId, Cursor) end).

stream_page(Session, CardId, Cursor, Limit) ->
    view_call(Session, fun(User) -> db_ffi:stream_page(User, CardId, Cursor, Limit) end).

card_view(Session, CardId) ->
    view_call(Session, fun(User) -> db_ffi:card_view(User, CardId) end).

range_view(Session, CardId, From, To) ->
    view_call(Session, fun(User) -> db_ffi:range_view(User, CardId, From, To) end).

agent_info(Session, AgentId) ->
    case session_user(Session) of
        {ok, _User} ->
            try db_ffi:agent_info(AgentId) of
                {agent_info, _, _, _, _, _} = Info -> {ok, Info};
                {error, _} = Error -> normalize_error(Error);
                _ -> {error, unavailable}
            catch _:_ -> {error, unavailable}
            end;
        {error, _} = Error -> normalize_error(Error)
    end.

view_call(Session, Fun) ->
    case session_user(Session) of
        {ok, User} ->
            try Fun(User) of
                {ok, _} = Ok -> Ok;
                {error, _} = Error -> normalize_error(Error);
                _ -> {error, unavailable}
            catch _:_ -> {error, unavailable}
            end;
        {error, _} = Error -> normalize_error(Error)
    end.

authorize(Info, Session) ->
    case runtime_ffi:resolve(Session) of
        {ok, SessionInfo} ->
            Checks = maps:get(agent, SessionInfo) =:= maps:get(id, Info)
                     andalso maps:get(user, SessionInfo) =:=
                             maps:get(principal, Info)
                     andalso maps:get(family, SessionInfo) =:=
                             maps:get(kind, Info),
            case Checks of
                true -> {ok, SessionInfo};
                false -> {error, denied}
            end;
        _ -> {error, denied}
    end.

session_user(Session) ->
    case runtime_ffi:resolve(Session) of
        {ok, SessionInfo} -> {ok, maps:get(user, SessionInfo)};
        _ -> {error, denied}
    end.

stop(Exchange) -> gen_server:stop(Exchange), nil.

init([]) -> {ok, #{}}.

handle_call({ask, Caller, CallerSession, Target, TargetSession, Request},
            From, State) ->
    spawn(fun() ->
        Reply = try do_ask(Caller, CallerSession, Target, TargetSession,
                           Request)
                catch _:_ -> {error, unavailable}
                end,
        gen_server:reply(From, Reply)
    end),
    {noreply, State};
handle_call(_, _, State) ->
    {reply, {error, denied}, State}.

handle_cast(_, State) -> {noreply, State}.
handle_info(_, State) -> {noreply, State}.

do_ask(Caller, CallerSession, Target, TargetSession,
       {ask_request, Question, Key, ClaimCaller, ClaimTarget}) ->
    CallerInfo = agent_ffi:info(Caller),
    TargetInfo = agent_ffi:info(Target),
    case {runtime_ffi:resolve(CallerSession),
          runtime_ffi:resolve(TargetSession)} of
        {{ok, SessionCaller}, {ok, SessionTarget}} ->
            CallerId = maps:get(id, CallerInfo),
            CallerPrincipal = maps:get(principal, CallerInfo),
            CallerKind = maps:get(kind, CallerInfo),
            TargetId = maps:get(id, TargetInfo),
            TargetKind = maps:get(kind, TargetInfo),
            TargetPrincipal = maps:get(principal, TargetInfo),
            Callable = maps:get(callable, TargetInfo),
            CUser = maps:get(user, SessionCaller),
            ValidQuestion = db_ffi:valid_field(Key)
                            andalso db_ffi:valid_field(Question)
                            andalso planner:valid_question(Question),
            case ValidQuestion of
                false -> {error, conflict};
                true ->
                    ClaimsEmpty = ClaimCaller =:= <<>>
                                  andalso ClaimTarget =:= <<>>,
                    InvokerOk = maps:get(agent, SessionCaller) =:= CallerId
                                andalso CUser =:= CallerPrincipal
                                andalso maps:get(family, SessionCaller)
                                        =:= CallerKind,
                    TargetOk = maps:get(agent, SessionTarget) =:= TargetId
                               andalso maps:get(user, SessionTarget)
                                       =:= TargetPrincipal
                               andalso maps:get(family, SessionTarget)
                                       =:= TargetKind,
                    Self = CallerId =:= TargetId,
                    Allowed = ClaimsEmpty andalso InvokerOk
                              andalso TargetOk andalso not Self
                              andalso TargetKind =:= <<"team">>
                              andalso lists:member(CUser, Callable)
                              andalso Key =/= <<>>
                              andalso ValidQuestion,
                    case Allowed of
                        false -> {error, denied};
                        true -> admit_and_run(Target, CallerId, TargetId,
                                              CUser, TargetPrincipal, Question,
                                              Key,
                                              maps:get(session_id, SessionCaller),
                                              maps:get(session_id, SessionTarget))
                    end
            end;
        _ -> {error, denied}
    end;
do_ask(_, _, _, _, _) ->
    {error, denied}.

admit_and_run(Target, CallerId, TargetId, CUser, TUser, Question, Key,
              CallerSessionId, TargetSessionId) ->
    case db_ffi:admit_call_session(Key, CallerId, TargetId, CUser, TUser, Question,
                                   CUser, <<"synthetic">>, 1, CallerSessionId) of
        {ok, RunId} ->
            case os:getenv("HANDOFF_CRASH_AFTER_ADMIT") of
                "1" -> erlang:halt(71);
                _ -> ok
            end,
            process_ffi:point(<<"after_admit">>),
            Call = #{call_id => Key, run_id => RunId,
                     card_id => <<"card-", Key/binary>>,
                     question => Question, principal => CUser,
                     sessions => [CallerSessionId, TargetSessionId]},
            case agent_ffi:execute(Target, Call) of
                {ok, Answer} ->
                    case db_ffi:receive_delivery(Key, CUser, CallerId,
                                                 CallerSessionId) of
                        {ok, _} -> {ok, {answer, Answer}};
                        %% Explicit idempotent replay reads the cached response.
                        {error, none} -> {ok, {answer, Answer}};
                        {error, Reason} -> normalize_error({error, Reason});
                        _ -> {error, unavailable}
                    end;
                {error, Reason} -> normalize_error({error, Reason})
            end;
        {error, Reason} -> normalize_error({error, Reason})
    end.

failure(cancelled) -> cancelled;
failure(denied) -> denied;
failure(busy) -> busy;
failure(blocked) -> blocked;
failure(stale) -> stale;
failure(conflict) -> conflict;
failure(_) -> unavailable.

normalize_error({error, Reason}) -> {error, failure(Reason)};
normalize_error(_) -> {error, unavailable}.

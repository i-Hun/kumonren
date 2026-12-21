-module(db_ffi).
-export([reset/0, counts/0, admit_call/9, admit_call_session/10,
         prepare_steps/4, execute_steps/4,
         commit_call/4, commit_call/5, existing_answer/1, private_steps/3,
         race_claims/5, public_race/4,
         claim_once/2, complete_claim/1, create_card/5, set_card_done/1,
         review_read/2, change_reviewer/4, resubmit/4, accept_review/3,
         receive_delivery/3, receive_delivery/4, valid_field/1,
         revoke_session/1, stop_call/1, delivery_state/1,
         stream_page/4,
         ensure_secret/0, secret/0, secret_length/0, session_count/0,
         binding_allowed/3, create_session/5, set_session_signature/2,
         session_lookup/1,
         list_view/1, counts_view/1, events_view/3, stream_view/3,
         card_view/2, range_view/4,
         side_counts/0, admission_state/1, agent_info/1, recover_orphans/0,
         simultaneous_asks/8, with_locked_execution/7]).

%% Every user value reaches PostgreSQL as a bind parameter. The psql meta
%% argument is a single-line quoted literal; control characters, backslash and
%% DEL are rejected before any port_command.
hp(Bin) when is_atom(Bin) -> hp(atom_to_binary(Bin, utf8));
hp(Bin) ->
    Escaped = binary:replace(Bin, <<"'">>, <<"''">>, [global]),
    case not valid_field(Bin) of
        true -> erlang:error({unsafe_sql_value, Bin});
        false -> [$', binary_to_list(Escaped), $']
    end.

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

one(P, Sql, Params) ->
    case scalar(P, Sql, Params) of
        {ok, <<"1">>} -> true;
        _ -> false
    end.
record_event(P, CardId, Kind, Audience, Payload) ->
    Sql = "INSERT INTO task_events(card_id,kind,audience,payload) "
          "VALUES($1,$2,$3,$4);",
    {ok, _} = exec(P, Sql, [hp(CardId), hp(Kind), hp(Audience), hp(Payload)]),
    ok.

record_shared(P, CardId, Kind, Payload) ->
    record_event(P, CardId, Kind, <<"shared">>, Payload).

card_step_count(P, CardId) ->
    case scalar(P, "SELECT count(*) FROM planner_steps WHERE card_id=$1;",
                [hp(CardId)]) of
        {ok, N} -> binary_to_integer(N);
        _ -> 0
    end.

ever_reviewer(P, CardId, User) ->
    one(P, "SELECT 1 FROM reviews WHERE card_id=$1 AND reviewer=$2 LIMIT 1;",
        [hp(CardId), hp(User)]).

card_access(P, CardId, User) ->
    Sql = "SELECT principal, planner_owner, coalesce(reviewer,''), state, version, "
          "review_revision, result_revision, coalesce(evidence_digest,''), "
          "coalesce(call_id,''), question, coalesce(agent_id,'') "
          "FROM cards WHERE card_id=$1;",
    case row(P, Sql, [hp(CardId)]) of
        {ok, [Principal, PlannerOwner, Reviewer, State, Version, ReviewRevision,
              ResultRevision, Evidence, CallId, Question, AgentId]} ->
            IsOwner = User =:= Principal,
            IsPlanner = User =:= PlannerOwner,
            IsReviewer = User =:= Reviewer andalso Reviewer =/= <<>>
                         andalso State =:= <<"in_review">>,
            case IsOwner orelse IsPlanner orelse IsReviewer of
                true ->
                    Role = if
                        IsOwner -> <<"owner">>;
                        IsPlanner -> <<"planner">>;
                        true -> <<"reviewer">>
                    end,
                    StepCount = case IsPlanner of
                        true -> card_step_count(P, CardId);
                        false -> 0
                    end,
                    {ok, #{card_id => CardId, role => Role, state => State,
                           principal => Principal, planner_owner => PlannerOwner,
                           reviewer => Reviewer,
                           version => binary_to_integer(Version),
                           review_revision => binary_to_integer(ReviewRevision),
                           result_revision => binary_to_integer(ResultRevision),
                           digest => Evidence, call_id => CallId,
                           question => Question, agent_id => AgentId,
                           steps_visible => IsPlanner, step_count => StepCount}};
                false ->
                    case ever_reviewer(P, CardId, User) of
                        true -> {error, stale};
                        false -> {error, denied}
                    end
            end;
        {error, none} -> {error, denied};
        Error -> Error
    end.

reset() ->
    Db = os:getenv("PGDATABASE"),
    Allowed = os:getenv("HANDOFF_ALLOW_RESET"),
    case {Db, Allowed} of
        {Name, "1"} when is_list(Name) ->
            case Name of
                "handoff_test" -> reset_db();
                _ -> erlang:error(reset_forbidden)
            end;
        _ -> erlang:error(reset_forbidden)
    end.

reset_db() ->
    with_db(fun(P) ->
        {ok, _} = exec(P,
            "TRUNCATE cards, blockers, calls, runs, reservations, queue, "
            "planner_steps, results, inbox, charges, reviews, task_events, "
            "slots, sessions, bindings, agents RESTART IDENTITY CASCADE;"
            "INSERT INTO agents VALUES "
            "('analyst','personal',NULL,'alice'),"
            "('review-agent','team','beta',NULL),"
            "('other','personal',NULL,'alice'),"
            "('bob-analyst','personal',NULL,'bob');"
            "INSERT INTO slots VALUES ('review-agent',NULL,0);"
            "INSERT INTO bindings VALUES "
            "('alice','analyst','personal'),"
            "('alice','other','personal'),"
            "('bob','bob-analyst','personal'),"
            "('team-beta','review-agent','team'),"
            "('rev-1','board','review'),"
            "('rev-2','board','review');", []),
        nil
    end).

counts() ->
    with_db(fun(P) ->
        {ok, Row} = row(P,
            "SELECT (SELECT count(*) FROM calls),"
            "(SELECT count(*) FROM cards),"
            "(SELECT count(*) FROM runs),"
            "(SELECT count(*) FROM reservations),"
            "(SELECT count(*) FROM queue),"
            "(SELECT count(*) FROM results),"
            "(SELECT count(*) FROM inbox),"
            "(SELECT count(*) FROM charges),"
            "(SELECT count(*) FROM planner_steps),"
            "(SELECT count(*) FROM slots WHERE active_call_id IS NOT NULL);", []),
        [Calls, Cards, Runs, Reservations, Queue, Results, Inbox, Charges, Steps, Slots] = Row,
        {counts, to_int(Calls), to_int(Cards), to_int(Runs), to_int(Reservations),
         to_int(Queue), to_int(Results), to_int(Inbox), to_int(Charges),
         to_int(Steps), to_int(Slots)}
    end).

to_int(Bin) -> binary_to_integer(Bin).

ensure_secret() ->
    case secret() of
        <<>> ->
            New = binary:encode_hex(crypto:strong_rand_bytes(32)),
            _ = with_db(fun(P) ->
                exec(P, "INSERT INTO runtime_secret(secret_id, secret) "
                        "VALUES('session-hmac', $1) "
                        "ON CONFLICT (secret_id) DO NOTHING;", [hp(New)])
            end),
            {ok, secret()};
        Secret -> {ok, Secret}
    end.

secret() ->
    case with_db(fun(P) ->
        scalar(P, "SELECT secret FROM runtime_secret "
                  "WHERE secret_id='session-hmac';", [])
    end) of
        {ok, Secret} -> Secret;
        _ -> <<>>
    end.

secret_length() ->
    case with_db(fun(P) ->
        scalar(P, "SELECT coalesce(max(length(secret)),0) FROM runtime_secret;", [])
    end) of
        {ok, Value} -> binary_to_integer(Value);
        _ -> 0
    end.

session_count() ->
    case with_db(fun(P) ->
        scalar(P, "SELECT count(*) FROM sessions;", [])
    end) of
        {ok, Value} -> binary_to_integer(Value);
        _ -> 0
    end.

binding_allowed(User, Agent, Family) ->
    Sql = "SELECT 1 FROM bindings b LEFT JOIN agents a ON a.agent_id=b.agent_id "
          "WHERE b.user_id=$1 AND b.agent_id=$2 AND b.family=$3 AND CASE "
          "WHEN b.family='personal' THEN a.kind='personal' AND a.owner=$1 "
          "WHEN b.family='team' THEN a.kind='team' AND ('team-' || a.team_id)=$1 "
          "WHEN b.family='review' THEN b.agent_id='board' "
          "ELSE false END;",
    with_db(fun(P) -> one(P, Sql, [hp(User), hp(Agent), hp(Family)]) end).

create_session(Id, User, Agent, Family, Ttl) ->
    Sql = "INSERT INTO sessions(session_id,user_id,agent_id,family,"
          "signature,expires_at) "
          "VALUES($1,$2,$3,$4,'',now() + ($5::int) * interval '1 second') "
          "RETURNING extract(epoch from expires_at)::bigint;",
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case row(T, Sql, [hp(Id), hp(User), hp(Agent), hp(Family),
                              integer_to_list(Ttl)]) of
                {ok, [Expires]} -> {ok, binary_to_integer(Expires)};
                Error -> Error
            end
        end)
    end).

set_session_signature(Id, Sig) ->
    with_db(fun(P) ->
        case exec(P, "UPDATE sessions SET signature=$1 WHERE session_id=$2;",
                  [hp(Sig), hp(Id)]) of
            {ok, _} -> {ok, updated};
            Error -> Error
        end
    end).

session_lookup(Id) ->
    Sql = "SELECT s.user_id, s.agent_id, s.family, s.signature, "
          "extract(epoch from s.expires_at)::bigint, "
          "(s.expires_at > now()), (s.revoked_at IS NULL) "
          "FROM sessions s JOIN bindings b ON b.user_id=s.user_id "
          "AND b.agent_id=s.agent_id AND b.family=s.family "
          "WHERE s.session_id=$1;",
    with_db(fun(P) ->
        case row(P, Sql, [hp(Id)]) of
            {ok, [User, Agent, Family, Signature, Expires, Live, Active]} ->
                {ok, #{user => User, agent => Agent, family => Family,
                       signature => Signature,
                       expires => binary_to_integer(Expires),
                       live => Live =:= <<"t">>,
                       active => Active =:= <<"t">>}};
            {error, none} -> {error, none};
            Error -> Error
        end
    end).

admit_call(CallId, Caller, Target, Principal, PlannerOwner, Question, Payer, Model, Maximum) ->
    admit_mode(normal, CallId, Caller, Target, Principal, PlannerOwner,
               Question, Payer, Model, Maximum, self(), <<>>).

admit_call_session(CallId, Caller, Target, Principal, PlannerOwner, Question,
                   Payer, Model, Maximum, SessionId) ->
    admit_mode(normal, CallId, Caller, Target, Principal, PlannerOwner,
               Question, Payer, Model, Maximum, self(), SessionId).

admit_mode(Mode, CallId, Caller, Target, Principal, PlannerOwner,
           Question, Payer, Model, Maximum, Parent, SessionId) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            {ok, _} = exec(T, "SELECT pg_advisory_xact_lock(hashtext($1));",
                           [hp(CallId)]),
            case existing_call(T, CallId, Caller, Principal, PlannerOwner,
                               Question, Target) of
                {ok, RunId} -> {ok, RunId};
                {readmit, RunId, CardId} ->
                    readmit_call(T, CallId, RunId, CardId, Target);
                replay -> admit_new(T, Mode, CallId, Caller, Target, Principal,
                                    PlannerOwner, Question, Payer, Model,
                                    Maximum, Parent, SessionId);
                Error -> Error
            end
        end)
    end).

existing_call(P, CallId, Caller, Principal, PlannerOwner, Question, Target) ->
    Sql = "SELECT coalesce(c.run_id,''), c.caller_agent, c.principal, "
          "c.question, c.target_agent, coalesce(k.planner_owner,''), "
          "c.state, coalesce(c.card_id,'') "
          "FROM calls c LEFT JOIN cards k ON k.card_id=c.card_id "
          "WHERE c.call_id=$1;",
    case row(P, Sql, [hp(CallId)]) of
        {ok, [RunId, SavedCaller, SavedPrincipal, SavedQuestion, SavedTarget,
              SavedOwner, State, CardId]} ->
            Saved = {SavedCaller, SavedPrincipal, SavedQuestion, SavedTarget,
                     SavedOwner},
            Expected = {Caller, Principal, Question, Target, PlannerOwner},
            case Saved =:= Expected of
                true ->
                    case {RunId, State} of
                        {<<>>, _} -> replay;
                        {_, <<"rolled_back">>} -> {readmit, RunId, CardId};
                        {_, <<"cancelled">>} -> {error, cancelled};
                        {_, _} -> {ok, RunId}
                    end;
                false -> {error, conflict}
            end;
        {error, none} -> replay;
        Error -> Error
    end.

%% A rolled-back call retried with the same key re-acquires its reservation,
%% run and queue rows; nothing new is inserted for the call.
readmit_call(P, CallId, RunId, CardId, Target) ->
    Lock = "SELECT coalesce(active_call_id,'') FROM slots WHERE agent_id=$1 FOR UPDATE;",
    case scalar(P, Lock, [hp(Target)]) of
        {ok, <<>>} ->
            case blockers(P, CardId) of
                {ok, 0} ->
                    {ok, _} = exec(P, "UPDATE calls SET state='running', ack=false "
                                      "WHERE call_id=$1 AND state='rolled_back';",
                                   [hp(CallId)]),
                    {ok, _} = exec(P, "UPDATE runs SET state='running' "
                                      "WHERE run_id=$1 AND state='rolled_back';",
                                   [hp(RunId)]),
                    {ok, _} = exec(P, "UPDATE reservations SET state='held' "
                                      "WHERE run_id=$1 AND state='released';",
                                   [hp(RunId)]),
                    {ok, _} = exec(P, "UPDATE queue SET state='queued' "
                                      "WHERE run_id=$1 AND state='cancelled';",
                                   [hp(RunId)]),
                    {ok, _} = exec(P, "UPDATE slots SET active_call_id=$1, "
                                      "version=version+1 WHERE agent_id=$2;",
                                   [hp(CallId), hp(Target)]),
                    {ok, _} = exec(P, "UPDATE cards SET state='in_progress', "
                                      "current_run_id=$1, version=version+1 "
                                      "WHERE card_id=$2 AND state='todo';",
                                   [hp(RunId), hp(CardId)]),
                    {ok, RunId};
                {ok, _} -> {error, blocked};
                {error, _} -> {error, blocked}
            end;
        {ok, _} -> {error, busy};
        {error, none} -> {error, denied};
        Error -> Error
    end.

admit_new(P, Mode, CallId, Caller, Target, Principal, PlannerOwner,
          Question, Payer, Model, Maximum, Parent, SessionId) ->
    CardId = <<"card-", CallId/binary>>,
    Lock = "SELECT coalesce(active_call_id,'') FROM slots WHERE agent_id=$1 FOR UPDATE;",
    case scalar(P, Lock, [hp(Target)]) of
        {ok, <<>>} ->
            case blockers(P, CardId) of
                {ok, 0} ->
                    case admit_gate(CallId) of
                        ok -> admit_inserts(P, Mode, CallId, CardId, Caller,
                                            Target, Principal, PlannerOwner,
                                            Question, Payer, Model, Maximum,
                                            Parent, SessionId);
                        Error -> Error
                    end;
                {ok, _} -> {error, blocked};
                {error, _} -> {error, blocked}
            end;
        {ok, _} -> {error, busy};
        {error, none} -> {error, denied};
        Error -> Error
    end.

blockers(P, CardId) ->
    Sql = "SELECT count(*) FROM blockers b JOIN cards c "
          "ON c.card_id=b.blocker_card_id "
          "WHERE b.card_id=$1 AND c.state <> 'done';",
    case scalar(P, Sql, [hp(CardId)]) of
        {ok, Count} -> {ok, binary_to_integer(Count)};
        Error -> Error
    end.

admit_inserts(P, Mode, CallId, CardId, Caller, Target, Principal, PlannerOwner,
              Question, Payer, Model, Maximum, Parent, SessionId) ->
    try
    RunId = <<"run-", CallId/binary>>,
    ReservationId = <<"res-", CallId/binary>>,
    QueueId = <<"queue-", CallId/binary>>,
    ChainId = <<"chain-", CallId/binary>>,
    IntentId = <<"intent-", CallId/binary>>,
    case ensure_card(P, CardId, CallId, Target, Principal, PlannerOwner, Question) of
        {ok, _} -> ok;
        {error, StopReason} -> throw({stop, StopReason})
    end,
    CallSql = "INSERT INTO calls(call_id,chain_id,caller_agent,target_agent,"
              "principal,question,state,card_id,caller_session) "
              "VALUES($1,$2,$3,$4,$5,$6,'running',$7,$8);",
    {ok, _} = exec(P, CallSql, [hp(CallId), hp(ChainId), hp(Caller), hp(Target),
                                hp(Principal), hp(Question), hp(CardId),
                                hp(SessionId)]),
    RunSql = "INSERT INTO runs(run_id,card_id,call_id,agent_id,principal,payer,"
             "model,maximum,state,intent_id) "
             "VALUES($1,$2,$3,$4,$5,$6,$7,$8,'running',$9);",
    {ok, _} = exec(P, RunSql, [hp(RunId), hp(CardId), hp(CallId), hp(Target),
                               hp(Principal), hp(Payer), hp(Model),
                               integer_to_list(Maximum), hp(IntentId)]),
    ReservationSql = "INSERT INTO reservations(reservation_id,run_id,payer,"
                     "model,maximum,state) VALUES($1,$2,$3,$4,$5,'held');",
    {ok, _} = exec(P, ReservationSql, [hp(ReservationId), hp(RunId), hp(Payer),
                                       hp(Model), integer_to_list(Maximum)]),
    QueueSql = "INSERT INTO queue(queue_id,run_id,agent_id,state) "
               "VALUES($1,$2,$3,'queued');",
    {ok, _} = exec(P, QueueSql, [hp(QueueId), hp(RunId), hp(Target)]),
    SlotSql = "UPDATE slots SET active_call_id=$1, version=version+1 "
              "WHERE agent_id=$2;",
    {ok, _} = exec(P, SlotSql, [hp(CallId), hp(Target)]),
    {ok, _} = exec(P, "UPDATE calls SET run_id=$1 WHERE call_id=$2;",
                   [hp(RunId), hp(CallId)]),
    {ok, _} = exec(P, "UPDATE cards SET current_run_id=$1 WHERE card_id=$2;",
                   [hp(RunId), hp(CardId)]),
    {ok, _} = exec(P, "UPDATE cards SET state='in_progress', version=version+1 "
                      "WHERE card_id=$1;", [hp(CardId)]),
    case Mode of
        hold ->
            Parent ! {held, self()},
            receive
                {release, commit} -> {ok, RunId};
                {release, rollback} -> {error, rolled_back}
            after 10000 -> {error, timeout}
            end;
        rollback -> {error, rolled_back};
        normal -> {ok, RunId}
    end
    catch throw:{stop, Stop} -> {error, Stop}
    end.

ensure_card(P, CardId, CallId, Target, Principal, PlannerOwner, Question) ->
    Sql = "SELECT agent_id, principal, planner_owner, coalesce(call_id,''), question "
          "FROM cards WHERE card_id=$1;",
    case row(P, Sql, [hp(CardId)]) of
        {ok, [Agent, SavedPrincipal, SavedOwner, SavedCall, SavedQuestion]} ->
            case {Agent, SavedPrincipal, SavedOwner, SavedCall, SavedQuestion} =:=
                 {Target, Principal, PlannerOwner, CallId, Question} of
                true -> {ok, existing};
                false -> {error, conflict}
            end;
        {error, none} ->
            Sql2 = "INSERT INTO cards(card_id,agent_id,principal,planner_owner,"
                   "call_id,question,title,state,version,review_revision) "
                   "VALUES($1,$2,$3,$4,$5,$6,$6,'todo',0,0);",
            {ok, _} = exec(P, Sql2, [hp(CardId), hp(Target), hp(Principal),
                                     hp(PlannerOwner), hp(CallId), hp(Question)]),
            {ok, inserted};
        Error -> Error
    end.

public_race(A, B, SA, SB) ->
    with_db(fun(P) ->
        {ok, _} = exec(P, "BEGIN;", []),
        {ok, _} = exec(P, "LOCK TABLE planner_steps IN ACCESS EXCLUSIVE MODE;", []),
        Parent = self(),
        spawn(fun() ->
            Parent ! {public_first,
                      (catch exchange:ask(A, SA, B, SB,
                          {ask_request, <<"sum 7">>, <<"public-1">>,
                           <<>>, <<>>}))}
        end),
        true = wait_blocked(100),
        spawn(fun() ->
            Parent ! {public_second,
                      (catch exchange:ask(A, SA, B, SB,
                          {ask_request, <<"sum 8">>, <<"public-2">>,
                           <<>>, <<>>}))}
        end),
        Second = receive
            {public_second, R2} -> R2
        after 3000 -> {error, unavailable}
        end,
        _ = exec(P, "ROLLBACK;", []),
        First = receive
            {public_first, R1} -> R1
        after 10000 -> {error, unavailable}
        end,
        {First, Second}
    end).

race_claims(FirstCall, FirstQuestion, SecondCall, SecondQuestion, Mode) ->
    Parent = self(),
    spawn(fun() ->
        Parent ! {first, admit_mode(hold, FirstCall, <<"analyst">>, <<"review-agent">>,
            <<"alice">>, <<"team-beta">>, FirstQuestion, <<"alice">>,
            <<"synthetic">>, 1, Parent, <<>>)}
    end),
    FirstPid = receive {held, Pid} -> Pid after 5000 -> error(no_hold) end,
    spawn(fun() ->
        Parent ! {second, admit_call(SecondCall, <<"analyst">>, <<"review-agent">>,
            <<"alice">>, <<"team-beta">>, SecondQuestion, <<"alice">>,
            <<"synthetic">>, 1)}
    end),
    Blocked = wait_blocked(100),
    Release = case Mode of <<"commit">> -> commit; _ -> rollback end,
    FirstPid ! {release, Release},
    FirstResult = receive {first, R1} -> R1 after 10000 -> {error, timeout} end,
    SecondResult = receive {second, R2} -> R2 after 10000 -> {error, timeout} end,
    {race, claim(FirstResult), claim(SecondResult), Blocked}.

claim({ok, RunId}) -> {admitted, RunId};
claim({error, busy}) -> {denied, <<"busy">>};
claim({error, blocked}) -> {denied, <<"blocked">>};
claim({error, rolled_back}) -> {denied, <<"rolled_back">>};
claim(_) -> {denied, <<"unavailable">>}.

wait_blocked(0) -> false;
wait_blocked(N) ->
    Sql = "SELECT count(*) FROM pg_stat_activity "
          "WHERE datname=current_database() AND cardinality(pg_blocking_pids(pid))>0;",
    case with_db(fun(P) ->
        case scalar(P, Sql, []) of
            {ok, Count} -> binary_to_integer(Count) > 0;
            _ -> false
        end
    end) of
        true -> true;
        false -> timer:sleep(10), wait_blocked(N-1)
    end.

complete_claim(RunId) ->
    _ = with_db(fun(P) ->
        tx(P, fun(T) ->
            Lock = "SELECT card_id, call_id FROM runs WHERE run_id=$1 FOR UPDATE;",
            case row(T, Lock, [hp(RunId)]) of
                {ok, [CardId, CallId]} ->
                    {ok, _} = exec(T, "UPDATE runs SET state='succeeded' WHERE run_id=$1;",
                                   [hp(RunId)]),
                    {ok, _} = exec(T, "UPDATE reservations SET state='settled' "
                                      "WHERE run_id=$1;", [hp(RunId)]),
                    {ok, _} = exec(T, "UPDATE queue SET state='done' WHERE run_id=$1;",
                                   [hp(RunId)]),
                    {ok, _} = exec(T, "UPDATE slots SET active_call_id=NULL, "
                                      "version=version+1 WHERE active_call_id=$1;",
                                   [hp(CallId)]),
                    {ok, _} = exec(T, "UPDATE cards SET state='done' WHERE card_id=$1;",
                                   [hp(CardId)]),
                    {ok, done};
                {error, none} -> {error, denied};
                Error -> Error
            end
        end)
    end),
    nil.

create_card(CardId, CallKey, Question, Reviewer, Blockers) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            Review = case Reviewer of <<>> -> <<>>; _ -> Reviewer end,
            Sql = "INSERT INTO cards(card_id,agent_id,principal,planner_owner,"
                  "call_id,question,title,state,version,review_revision,reviewer) "
                  "VALUES($1,'review-agent','alice','team-beta',$2,$3,$3,'todo',0,0,$4);",
            {ok, _} = exec(T, Sql, [hp(CardId), hp(CallKey), hp(Question), hp(Review)]),
            BlockSql = "INSERT INTO blockers(card_id,blocker_card_id) VALUES($1,$2);",
            lists:foreach(fun(Blocker) ->
                {ok, _} = exec(T, BlockSql, [hp(CardId), hp(Blocker)])
            end, Blockers),
            {ok, created}
        end)
    end),
    nil.

set_card_done(CardId) ->
    with_db(fun(P) ->
        {ok, _} = exec(P, "UPDATE cards SET state='done' WHERE card_id=$1;",
                       [hp(CardId)]),
        nil
    end).
prepare_steps(CardId, CallId, Question, Owner) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case owns_card(T, CardId, CallId, Owner) of
                true ->
                    {ok, [[Count]]} = exec(T,
                        "SELECT count(*) FROM planner_steps WHERE card_id=$1;",
                        [hp(CardId)]),
                    case Count of
                        <<"0">> ->
                            Ops = planner:plan(Question),
                            ok = lists:foldl(fun({Op, Idx}, Acc) ->
                                Sql = "INSERT INTO planner_steps(card_id,idx,op) "
                                      "VALUES($1,$2,$3) ON CONFLICT (card_id,idx) "
                                      "DO NOTHING;",
                                {ok, _} = exec(T, Sql, [hp(CardId), integer_to_list(Idx),
                                                        hp(Op)]),
                                Acc
                            end, ok, lists:zip(Ops, lists:seq(0, length(Ops)-1))),
                            {ok, prepared};
                        _ -> {ok, prepared}
                    end;
                false -> {error, denied}
            end
        end)
    end).

execute_steps(CardId, CallId, Question, Owner) ->
    case with_db(fun(P) ->
        tx(P, fun(T) ->
            case owns_card(T, CardId, CallId, Owner) of
                false -> {error, denied};
                true ->
                    Sql = "SELECT idx, op, coalesce(output,'') FROM planner_steps "
                          "WHERE card_id=$1 ORDER BY idx;",
                    case exec(T, Sql, [hp(CardId)]) of
                        {ok, Rows} ->
                            case run_rows(T, CardId, Rows, Question, <<>>) of
                                {ok, Answer} when Answer =/= <<>> ->
                                    Digest = binary:encode_hex(crypto:hash(sha256, Answer)),
                                    {ok, {Answer, Digest}};
                                {ok, _} -> {error, empty_plan};
                                Error -> Error
                            end;
                        Error -> Error
                    end
            end
        end)
    end) of
        {ok, {Answer, Digest}} -> {ok, Answer, Digest};
        Error -> Error
    end.

run_rows(_P, _CardId, [], _Input, Last) -> {ok, Last};
run_rows(P, CardId, [[Idx, Op, Output] | Rest], Input, _Last) ->
    case Output of
        <<>> ->
            case op_atom(Op) of
                {ok, OpAtom} ->
                    case planner:execute(OpAtom, Input) of
                        {ok, Next} ->
                            Sql = "UPDATE planner_steps SET output=$1, executed_at=now() "
                                  "WHERE card_id=$2 AND idx=$3;",
                            {ok, _} = exec(P, Sql, [hp(Next), hp(CardId), hp(Idx)]),
                            run_rows(P, CardId, Rest, Next, Next);
                        {error, Reason} -> {error, Reason}
                    end;
                error -> {error, invalid_step}
            end;
        _ -> run_rows(P, CardId, Rest, Output, Output)
    end.

op_atom(Bin) ->
    Known = [{<<"extract">>, extract}, {<<"sum">>, sum}, {<<"render">>, render}],
    case lists:keyfind(Bin, 1, Known) of
        {_, Atom} -> {ok, Atom};
        false -> error
    end.

owns_card(P, CardId, CallId, Owner) ->
    Sql = "SELECT 1 FROM cards WHERE card_id=$1 AND call_id=$2 AND planner_owner=$3 "
          "FOR UPDATE;",
    one(P, Sql, [hp(CardId), hp(CallId), hp(Owner)]).

existing_answer(CallId) ->
    with_db(fun(P) ->
        case row(P, "SELECT payload FROM results WHERE call_id=$1;", [hp(CallId)]) of
            {ok, [Answer]} -> {ok, Answer};
            {error, none} -> none;
            Error -> Error
        end
    end).

commit_call(CallId, Answer, Digest, Amount) ->
    commit_call(CallId, Answer, Digest, Amount, []).

commit_call(CallId, Answer, Digest, Amount, Sessions) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            Lock = "SELECT coalesce(run_id,''), card_id, state FROM calls "
                   "WHERE call_id=$1 FOR UPDATE;",
            case row(T, Lock, [hp(CallId)]) of
                {ok, [RunId, CardId, State]} ->
                    case {session_fence(T, Sessions), State} of
                        {revoked, _} -> {error, cancelled};
                        {ok, <<"cancelled">>} -> {error, cancelled};
                        {ok, <<"running">>} ->
                            case row(T, "SELECT digest, payload FROM results WHERE call_id=$1;",
                                     [hp(CallId)]) of
                                {ok, [SavedDigest, SavedAnswer]} ->
                                    case SavedDigest =:= Digest of
                                        true -> {ok, SavedAnswer};
                                        false -> {error, conflict}
                                    end;
                                {error, none} -> insert_outcome(T, CallId, RunId, CardId,
                                                                 Answer, Digest, Amount);
                                Error -> Error
                            end;
                        {ok, _} -> {error, conflict}
                    end;
                {error, none} -> {error, denied};
                Error -> Error
            end
        end)
    end).

insert_outcome(P, CallId, RunId, CardId, Answer, Digest, Amount) ->
    ResultSql = "INSERT INTO results(call_id,card_id,run_id,revision,digest,payload) "
                "VALUES($1,$2,$3,1,$4,$5);",
    {ok, _} = exec(P, ResultSql, [hp(CallId), hp(CardId), hp(RunId),
                                  hp(Digest), hp(Answer)]),
    {ok, [[Principal, Caller]]} = exec(P,
        "SELECT principal, caller_agent FROM calls WHERE call_id=$1;", [hp(CallId)]),
    InboxSql = "INSERT INTO inbox(inbox_id,call_id,principal,agent_id,digest,payload) "
               "VALUES('inbox-' || $1,$1,$2,$3,$4,$5);",
    {ok, _} = exec(P, InboxSql, [hp(CallId), hp(Principal), hp(Caller),
                                 hp(Digest), hp(Answer)]),
    ChargeSql = "INSERT INTO charges(charge_id,call_id,run_id,amount) "
                "VALUES('charge-' || $1,$1,$2,$3);",
    {ok, _} = exec(P, ChargeSql, [hp(CallId), hp(RunId),
                                  integer_to_list(Amount)]),
    CallSql = "UPDATE calls SET state='committed', result_revision=1, ack=false "
              "WHERE call_id=$1;",
    {ok, _} = exec(P, CallSql, [hp(CallId)]),
    {ok, _} = exec(P, "UPDATE runs SET state='succeeded' WHERE run_id=$1;",
                   [hp(RunId)]),
    {ok, _} = exec(P, "UPDATE reservations SET state='settled' WHERE run_id=$1;",
                   [hp(RunId)]),
    {ok, _} = exec(P, "UPDATE queue SET state='done' WHERE run_id=$1;",
                   [hp(RunId)]),
    SlotSql = "UPDATE slots SET active_call_id=NULL, version=version+1 "
              "WHERE active_call_id=$1;",
    {ok, _} = exec(P, SlotSql, [hp(CallId)]),
    {ok, [Reviewer, ReviewRevision]} = row(P,
        "SELECT coalesce(reviewer,''), review_revision FROM cards WHERE card_id=$1;",
        [hp(CardId)]),
    case Reviewer of
        <<>> ->
            {ok, _} = exec(P, "UPDATE cards SET state='done', result_revision=1, "
                              "evidence_digest=$1 WHERE card_id=$2;",
                           [hp(Digest), hp(CardId)]);
        _ ->
            NewRevision = binary_to_integer(ReviewRevision) + 1,
            ReviewId = <<"review-", CardId/binary, "-",
                         (integer_to_binary(NewRevision))/binary>>,
            ReviewSql = "INSERT INTO reviews(review_id,card_id,run_id,result_revision,"
                        "digest,reviewer,state,revision) "
                        "VALUES($1,$2,$3,1,$4,$5,'requested',$6);",
            {ok, _} = exec(P, ReviewSql, [hp(ReviewId), hp(CardId), hp(RunId),
                                          hp(Digest), hp(Reviewer),
                                          integer_to_list(NewRevision)]),
            {ok, _} = exec(P, "UPDATE cards SET state='in_review', result_revision=1, "
                              "review_revision=$1, evidence_digest=$2, "
                              "version=version+1 WHERE card_id=$3;",
                           [integer_to_list(NewRevision), hp(Digest), hp(CardId)]),
            record_shared(P, CardId, <<"review.requested">>, ReviewId)
    end,
    {ok, StepRows} = exec(P,
        "SELECT op, coalesce(output,'') FROM planner_steps "
        "WHERE card_id=$1 ORDER BY idx;", [hp(CardId)]),
    lists:foreach(fun([Op, Output]) ->
        record_event(P, CardId, <<"planner.step">>, <<"planner">>,
                     <<Op/binary, ": ", Output/binary>>)
    end, StepRows),
    record_shared(P, CardId, <<"result.committed">>, Digest),
    {ok, Answer}.

private_steps(CallId, AgentId, Principal) ->
    with_db(fun(P) ->
        CardSql = "SELECT card_id, agent_id, planner_owner FROM cards "
                  "WHERE call_id=$1;",
        case row(P, CardSql, [hp(CallId)]) of
            {ok, [CardId, SavedAgent, Owner]} ->
                case SavedAgent =:= AgentId andalso Owner =:= Principal of
                    true ->
                        StepSql = "SELECT idx, op, coalesce(output,'') FROM planner_steps "
                                  "WHERE card_id=$1 ORDER BY idx;",
                        case exec(P, StepSql, [hp(CardId)]) of
                            {ok, Rows} ->
                                {ok, [{planner_step, binary_to_integer(Idx), Op, Out}
                                      || [Idx, Op, Out] <- Rows]};
                            Error -> Error
                        end;
                    false -> {error, denied}
                end;
            {error, none} -> {error, denied};
            Error -> Error
        end
    end).
list_view(User) ->
    with_db(fun(P) ->
        Sql = "SELECT card_id, state, principal, planner_owner, "
              "coalesce(reviewer,''), result_revision, "
              "CASE WHEN planner_owner=$1 THEN "
              "(SELECT count(*) FROM planner_steps ps "
              " WHERE ps.card_id=cards.card_id) ELSE 0 END "
              "FROM cards WHERE principal=$1 OR planner_owner=$1 "
              "OR (reviewer=$1 AND state='in_review');",
        case exec(P, Sql, [hp(User)]) of
            {ok, Rows} ->
                {ok, [list_summary(Row, User) || Row <- Rows]};
            Error -> Error
        end
    end).

list_summary([CardId, State, Principal, PlannerOwner, Reviewer, ResultRevision,
              StepCount], User) ->
    Role = if
        User =:= Principal -> <<"owner">>;
        User =:= PlannerOwner -> <<"planner">>;
        true -> <<"reviewer">>
    end,
    {card_summary, CardId, State, Role, binary_to_integer(StepCount),
     Reviewer, binary_to_integer(ResultRevision)}.

counts_view(User) ->
    with_db(fun(P) ->
        Sql = "WITH visible AS ("
              "SELECT card_id, principal, planner_owner FROM cards "
              "WHERE principal=$1 OR planner_owner=$1 "
              "OR (reviewer=$1 AND state='in_review')) "
              "SELECT "
              "(SELECT count(*) FROM visible), "
              "(SELECT count(*) FROM calls c "
              " JOIN visible v ON v.card_id=c.card_id), "
              "(SELECT count(*) FROM runs r "
              " JOIN visible v ON v.card_id=r.card_id), "
              "(SELECT count(*) FROM results r "
              " JOIN visible v ON v.card_id=r.card_id), "
              "(SELECT count(*) FROM inbox i "
              " JOIN calls c ON c.call_id=i.call_id "
              " JOIN visible v ON v.card_id=c.card_id), "
              "(SELECT count(*) FROM charges ch "
              " JOIN calls c ON c.call_id=ch.call_id "
              " JOIN visible v ON v.card_id=c.card_id), "
              "(SELECT count(*) FROM planner_steps ps "
              " JOIN cards k ON k.card_id=ps.card_id "
              " WHERE k.planner_owner=$1), "
              "(SELECT count(*) FROM reviews r "
              " JOIN visible v ON v.card_id=r.card_id "
              " WHERE r.state='requested' "
              " AND (r.reviewer=$1 OR v.principal=$1)), "
              "(SELECT count(*) FROM task_events e "
              " JOIN visible v ON v.card_id=e.card_id "
              " WHERE (v.planner_owner=$1 OR e.audience='shared'));",
        case row(P, Sql, [hp(User)]) of
            {ok, [C1, C2, C3, C4, C5, C6, C7, C8, C9]} ->
                {ok, {scoped_counts, binary_to_integer(C1),
                      binary_to_integer(C2), binary_to_integer(C3),
                      binary_to_integer(C4), binary_to_integer(C5),
                      binary_to_integer(C6), binary_to_integer(C7),
                      binary_to_integer(C8), binary_to_integer(C9)}};
            Error -> Error
        end
    end).

events_view(User, CardId, AfterSeq) ->
    with_db(fun(P) ->
        case card_access(P, CardId, User) of
            {ok, Access} ->
                Filter = case maps:get(steps_visible, Access) of
                    true -> "";
                    false -> " AND audience='shared'"
                end,
                Sql = "SELECT seq, kind, payload FROM task_events "
                      "WHERE card_id=$1 AND seq > $2" ++ Filter ++
                      " ORDER BY seq LIMIT 200;",
                case exec(P, Sql, [hp(CardId), integer_to_list(AfterSeq)]) of
                    {ok, Rows} ->
                        Events = [{task_event, binary_to_integer(Seq), Kind, Payload}
                                  || [Seq, Kind, Payload] <- Rows],
                        Next = case Events of
                            [] -> AfterSeq;
                            _ -> element(2, lists:last(Events))
                        end,
                        {ok, {event_page, Next, Events}};
                    Error -> Error
                end;
            {error, _} = Error -> Error
        end
    end).

stream_view(User, CardId, Cursor) ->
    stream_page(User, CardId, Cursor, 50).

stream_page(User, CardId, Cursor, Limit) ->
    Clamped = max(1, min(50, Limit)),
    with_db(fun(P) ->
        case card_access(P, CardId, User) of
            {ok, Access} ->
                Filter = case maps:get(steps_visible, Access) of
                    true -> "";
                    false -> " AND audience='shared'"
                end,
                Sql = "SELECT seq, kind, payload FROM task_events "
                      "WHERE card_id=$1 AND seq > $2" ++ Filter ++
                      " ORDER BY seq LIMIT $3;",
                case exec(P, Sql, [hp(CardId), integer_to_list(Cursor),
                                   integer_to_list(Clamped)]) of
                    {ok, Rows} ->
                        Frames = [{sse_frame, binary_to_integer(Seq), Kind, Payload}
                                  || [Seq, Kind, Payload] <- Rows],
                        Next = case Frames of
                            [] -> Cursor;
                            _ -> element(2, lists:last(Frames))
                        end,
                        {ok, {sse_page, Next, Frames}};
                    Error -> Error
                end;
            {error, _} = Error -> Error
        end
    end).

card_view(User, CardId) ->
    with_db(fun(P) ->
        case card_access(P, CardId, User) of
            {ok, A} ->
                {ok, {card_view, maps:get(card_id, A), maps:get(state, A),
                      maps:get(version, A), maps:get(review_revision, A),
                      maps:get(result_revision, A), maps:get(digest, A),
                      maps:get(reviewer, A), maps:get(step_count, A),
                      maps:get(steps_visible, A)}};
            {error, _} = Error -> Error
        end
    end).

range_view(User, CardId, From, To) ->
    with_db(fun(P) ->
        case card_access(P, CardId, User) of
            {ok, _} ->
                Sql = "SELECT payload FROM results WHERE card_id=$1 "
                      "ORDER BY revision DESC LIMIT 1;",
                case scalar(P, Sql, [hp(CardId)]) of
                    {ok, Payload} ->
                        Size = byte_size(Payload),
                        case From >= 0 andalso To >= From andalso To =< Size of
                            true -> {ok, binary_part(Payload, From, To - From)};
                            false -> {error, conflict}
                        end;
                    {error, none} -> {error, conflict};
                    Error -> Error
                end;
            {error, _} = Error -> Error
        end
    end).

claim_once(CallId, Question) ->
    claim(admit_call(CallId, <<"analyst">>, <<"review-agent">>, <<"alice">>,
                     <<"team-beta">>, Question, <<"alice">>, <<"synthetic">>, 1)).

review_read(ReviewId, Principal) ->
    with_db(fun(P) ->
        Sql = "SELECT r.review_id, r.revision, r.digest, r.reviewer, r.state, "
              "c.reviewer, c.review_revision, c.version "
              "FROM reviews r JOIN cards c ON c.card_id=r.card_id "
              "WHERE r.review_id=$1;",
        case row(P, Sql, [hp(ReviewId)]) of
            {ok, [Id, Revision, Digest, Reviewer, State, CardReviewer,
                  CardRevision, Version]} ->
                Allowed = Reviewer =:= Principal
                          andalso State =:= <<"requested">>
                          andalso CardReviewer =:= Principal
                          andalso Revision =:= CardRevision,
                case Allowed of
                    true -> {review, Id, binary_to_integer(Revision), Digest,
                             Reviewer, State, binary_to_integer(Version)};
                    false ->
                        case Reviewer =:= Principal of
                            true -> {error, stale};
                            false -> {error, denied}
                        end
                end;
            {error, none} -> {error, denied};
            Error -> Error
        end
    end).

change_reviewer(CardId, Principal, NewReviewer, ExpectedVersion) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            Lock = "SELECT principal, reviewer, review_revision, version, state "
                   "FROM cards WHERE card_id=$1 FOR UPDATE;",
            case row(T, Lock, [hp(CardId)]) of
                {ok, [Owner, OldReviewer, ReviewRevision, Version, State]} ->
                    case Owner =:= Principal andalso
                         Version =:= integer_to_binary(ExpectedVersion) andalso
                         State =:= <<"in_review">> of
                        false -> {error, stale};
                        true ->
                            case OldReviewer =/= NewReviewer of
                                false -> {error, conflict};
                                true ->
                                    {ok, _} = exec(T,
                                        "UPDATE reviews SET state='superseded' "
                                        "WHERE card_id=$1 AND state='requested';",
                                        [hp(CardId)]),
                                    NewRevision = binary_to_integer(ReviewRevision) + 1,
                                    NewVersion = binary_to_integer(Version) + 1,
                                    {ok, _} = exec(T,
                                        "UPDATE cards SET reviewer=$1, "
                                        "review_revision=$2, version=$3, "
                                        "state='in_progress' WHERE card_id=$4;",
                                        [hp(NewReviewer), integer_to_list(NewRevision),
                                         integer_to_list(NewVersion), hp(CardId)]),
                                    record_shared(T, CardId, <<"review.reassigned">>,
                                                  NewReviewer),
                                    {ok, {NewRevision, NewVersion}}
                            end
                    end;
                {error, none} -> {error, denied};
                Error -> Error
            end
        end)
    end).

resubmit(CardId, Principal, Digest, ExpectedVersion) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            Lock = "SELECT planner_owner, reviewer, review_revision, "
                   "result_revision, evidence_digest, version, state, current_run_id "
                   "FROM cards WHERE card_id=$1 FOR UPDATE;",
            case row(T, Lock, [hp(CardId)]) of
                {ok, [Owner, Reviewer, ReviewRevision, ResultRevision, Evidence,
                      Version, State, RunId]} ->
                    Checks = Owner =:= Principal
                             andalso Reviewer =/= <<>>
                             andalso Evidence =:= Digest
                             andalso Version =:= integer_to_binary(ExpectedVersion)
                             andalso State =:= <<"in_progress">>
                             andalso ResultRevision =/= <<"0">>,
                    case Checks of
                        false ->
                            case Evidence =:= Digest andalso Owner =:= Principal of
                                true -> {error, stale};
                                false -> {error, conflict}
                            end;
                        true ->
                            Revision = binary_to_integer(ReviewRevision),
                            case row(T, "SELECT state, digest FROM reviews WHERE "
                                        "review_id=$1;",
                                     [hp(<<"review-", CardId/binary, "-",
                                            (integer_to_binary(Revision))/binary>>)]) of
                                {ok, [<<"requested">>, Digest]} ->
                                    {ok, revision_tuple(CardId, Revision, Digest,
                                                        Reviewer, <<"requested">>,
                                                        ExpectedVersion)};
                                _ ->
                                    ReviewId = <<"review-", CardId/binary, "-",
                                                 (integer_to_binary(Revision))/binary>>,
                                    ReviewSql = "INSERT INTO reviews(review_id,card_id,"
                                                "run_id,result_revision,digest,reviewer,"
                                                "state,revision) "
                                                "VALUES($1,$2,$3,$4,$5,$6,'requested',$7);",
                                    {ok, _} = exec(T, ReviewSql,
                                        [hp(ReviewId), hp(CardId), hp(RunId),
                                         hp(ResultRevision), hp(Digest), hp(Reviewer),
                                         integer_to_list(Revision)]),
                                    NewVersion = ExpectedVersion + 1,
                                    {ok, _} = exec(T,
                                        "UPDATE cards SET state='in_review', version=$1 "
                                        "WHERE card_id=$2;",
                                        [integer_to_list(NewVersion), hp(CardId)]),
                                    record_shared(T, CardId, <<"review.requested">>,
                                                  ReviewId),
                                    {ok, revision_tuple(CardId, Revision, Digest,
                                                        Reviewer, <<"requested">>,
                                                        NewVersion)}
                            end
                    end;
                {error, none} -> {error, denied};
                Error -> Error
            end
        end)
    end).

revision_tuple(CardId, Revision, Digest, Reviewer, State, Version) ->
    {review, <<"review-", CardId/binary, "-",
               (integer_to_binary(Revision))/binary>>, Revision, Digest,
     Reviewer, State, Version}.

accept_review(ReviewId, Principal, ExpectedVersion) ->
    case with_db(fun(P) ->
        tx(P, fun(T) ->
            Lock = "SELECT c.card_id, c.reviewer, c.review_revision, c.version, "
                   "c.state, r.state, r.reviewer, r.revision "
                   "FROM reviews r JOIN cards c ON c.card_id=r.card_id "
                   "WHERE r.review_id=$1 FOR UPDATE OF c, r;",
            case row(T, Lock, [hp(ReviewId)]) of
                {ok, [CardId, CardReviewer, CardRevision, Version, CardState,
                      ReviewState, ReviewReviewer, ReviewRevision]} ->
                    Allowed = ReviewReviewer =:= Principal
                              andalso CardReviewer =:= Principal
                              andalso ReviewState =:= <<"requested">>
                              andalso ReviewRevision =:= CardRevision
                              andalso Version =:= integer_to_binary(ExpectedVersion)
                              andalso CardState =:= <<"in_review">>,
                    case Allowed of
                        false -> {error, stale};
                        true ->
                            {ok, _} = exec(T,
                                "UPDATE reviews SET state='accepted' WHERE review_id=$1;",
                                [hp(ReviewId)]),
                            {ok, _} = exec(T,
                                "UPDATE cards SET state='done', version=version+1 "
                                "WHERE card_id=$1;",
                                [hp(CardId)]),
                            record_shared(T, CardId, <<"review.accepted">>, ReviewId),
                            {ok, done}
                    end;
                {error, none} -> {error, denied};
                Error -> Error
            end
        end)
    end) of
        {ok, done} -> nil;
        {error, _} = Error -> Error
    end.

receive_delivery(CallId, Principal, AgentId) ->
    receive_delivery(CallId, Principal, AgentId, <<>>).

receive_delivery(CallId, Principal, AgentId, SessionId) ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            case session_fence(T, SessionId) of
                revoked -> {error, denied};
                ok ->
                    Sql = "SELECT payload FROM inbox WHERE call_id=$1 AND principal=$2 "
                          "AND agent_id=$3 AND delivered_at IS NULL FOR UPDATE;",
                    case row(T, Sql, [hp(CallId), hp(Principal), hp(AgentId)]) of
                        {ok, [Payload]} ->
                            {ok, _} = exec(T,
                                "UPDATE inbox SET delivered_at=now() WHERE call_id=$1 "
                                "AND principal=$2 AND agent_id=$3;",
                                [hp(CallId), hp(Principal), hp(AgentId)]),
                            {ok, _} = exec(T,
                                "UPDATE calls SET ack=true WHERE call_id=$1;",
                                [hp(CallId)]),
                            {ok, Payload};
                        {error, none} -> {error, none};
                        Error -> Error
                    end
            end
        end)
    end).

session_fence(_P, []) -> ok;
session_fence(P, Sessions) when is_binary(Sessions) ->
    session_fence(P, [Sessions]);
session_fence(P, Sessions) ->
    case lists:all(fun(Sid) -> session_live(P, Sid) end, Sessions) of
        true -> ok;
        false -> revoked
    end.

session_live(_P, <<>>) -> true;
session_live(P, Sid) ->
    one(P, "SELECT 1 FROM sessions WHERE session_id=$1 "
           "AND revoked_at IS NULL AND expires_at > now();", [hp(Sid)]).

session_revoked(P, Sid) ->
    not session_live(P, Sid).

revoke_session(SessionId) ->
    with_db(fun(P) ->
        case exec(P, "UPDATE sessions SET revoked_at=now() "
                     "WHERE session_id=$1 AND revoked_at IS NULL "
                     "RETURNING session_id;", [hp(SessionId)]) of
            {ok, [_ | _]} -> {ok, revoked};
            {ok, []} -> {error, none};
            Error -> Error
        end
    end).

stop_call(CallId) ->
    _ = with_db(fun(P) ->
        tx(P, fun(T) ->
            Lock = "SELECT coalesce(run_id,''), coalesce(card_id,''), state "
                   "FROM calls WHERE call_id=$1 FOR UPDATE;",
            case row(T, Lock, [hp(CallId)]) of
                {ok, [RunId, CardId, <<"running">>]} ->
                    cancel_call(T, CallId, RunId, CardId);
                {ok, [_, _, State]} -> {ok, State};
                {error, none} -> {error, denied};
                Error -> Error
            end
        end)
    end),
    nil.

cancel_call(T, CallId, RunId, CardId) ->
    case RunId of
        <<>> -> ok;
        _ ->
            {ok, _} = exec(T, "UPDATE runs SET state='cancelled' "
                              "WHERE run_id=$1 AND state='running';", [hp(RunId)]),
            {ok, _} = exec(T, "UPDATE reservations SET state='released' "
                              "WHERE run_id=$1 AND state='held';", [hp(RunId)]),
            {ok, _} = exec(T, "UPDATE queue SET state='cancelled' "
                              "WHERE run_id=$1 AND state='queued';", [hp(RunId)])
    end,
    {ok, _} = exec(T, "UPDATE calls SET state='cancelled' "
                      "WHERE call_id=$1 AND state='running';", [hp(CallId)]),
    {ok, _} = exec(T, "UPDATE slots SET active_call_id=NULL, version=version+1 "
                      "WHERE active_call_id=$1;", [hp(CallId)]),
    case CardId of
        <<>> -> ok;
        _ ->
            {ok, _} = exec(T, "UPDATE cards SET state='todo', current_run_id=NULL "
                              "WHERE card_id=$1 AND state='in_progress';", [hp(CardId)]),
            record_shared(T, CardId, <<"call.cancelled">>, CallId)
    end,
    {ok, cancelled}.

delivery_state(CallId) ->
    with_db(fun(P) ->
        Sql = "SELECT (SELECT ack FROM calls WHERE call_id=$1), "
              "coalesce((SELECT delivered_at IS NOT NULL FROM inbox "
              "WHERE call_id=$1 LIMIT 1), false);",
        case row(P, Sql, [hp(CallId)]) of
            {ok, [Ack, Delivered]} ->
                {delivery_state, Ack =:= <<"t">>, Delivered =:= <<"t">>};
            _ -> {delivery_state, false, false}
        end
    end).

admit_gate(CallId) ->
    case os:getenv("HANDOFF_ADMIT_GATE") of
        false -> ok;
        "" -> ok;
        Dir ->
            ok = file:write_file(filename:join(Dir, "entered"), CallId),
            admit_gate_wait(filename:join(Dir, "release"), 6000)
    end.

admit_gate_wait(_Release, 0) -> {error, timeout};
admit_gate_wait(Release, N) ->
    case filelib:is_file(Release) of
        true -> ok;
        false -> timer:sleep(5), admit_gate_wait(Release, N - 1)
    end.

side_counts() ->
    with_db(fun(P) ->
        {ok, Row} = row(P,
            "SELECT (SELECT count(*) FROM calls),"
            "(SELECT count(*) FROM cards),"
            "(SELECT count(*) FROM runs),"
            "(SELECT count(*) FROM reservations),"
            "(SELECT count(*) FROM queue),"
            "(SELECT count(*) FROM results),"
            "(SELECT count(*) FROM inbox),"
            "(SELECT count(*) FROM charges),"
            "(SELECT count(*) FROM slots WHERE active_call_id IS NOT NULL);", []),
        [Calls, Cards, Runs, Reservations, Queue, Results, Inbox, Charges,
         Slots] = Row,
        {side_counts, to_int(Calls), to_int(Cards), to_int(Runs),
         to_int(Reservations), to_int(Queue), to_int(Results), to_int(Inbox),
         to_int(Charges), to_int(Slots)}
    end).

admission_state(CallId) ->
    with_db(fun(P) ->
        Sql = "SELECT c.state, coalesce(r.state,''), coalesce(res.state,''), "
              "coalesce(q.state,''), coalesce(k.state,''), "
              "coalesce((SELECT active_call_id FROM slots "
              "WHERE agent_id=c.target_agent),'') "
              "FROM calls c "
              "LEFT JOIN runs r ON r.call_id=c.call_id "
              "LEFT JOIN reservations res ON res.run_id=r.run_id "
              "LEFT JOIN queue q ON q.run_id=r.run_id "
              "LEFT JOIN cards k ON k.card_id=c.card_id "
              "WHERE c.call_id=$1;",
        case row(P, Sql, [hp(CallId)]) of
            {ok, [CallState, RunState, ResState, QueueState, CardState, Active]} ->
                {admission_state, CallState, RunState, ResState, QueueState,
                 CardState, Active};
            {error, none} ->
                {admission_state, <<>>, <<>>, <<>>, <<>>, <<>>, <<>>};
            _ ->
                {admission_state, <<>>, <<>>, <<>>, <<>>, <<>>, <<>>}
        end
    end).

agent_info(AgentId) ->
    with_db(fun(P) ->
        Sql = "SELECT a.agent_id, a.kind, coalesce(a.team_id,''), "
              "coalesce(s.active_call_id,'') FROM agents a "
              "LEFT JOIN slots s ON s.agent_id=a.agent_id "
              "WHERE a.agent_id=$1;",
        case row(P, Sql, [hp(AgentId)]) of
            {ok, [Id, Kind, Team, Active]} ->
                {agent_info, Id, Kind, Team, Active =/= <<>>, Active};
            _ -> {error, denied}
        end
    end).

recover_orphans() ->
    with_db(fun(P) ->
        tx(P, fun(T) ->
            Sql = "SELECT s.agent_id, s.active_call_id, coalesce(c.run_id,''), "
                  "coalesce(c.card_id,''), coalesce(c.caller_session,'') "
                  "FROM slots s "
                  "JOIN calls c ON c.call_id=s.active_call_id "
                  "WHERE s.active_call_id IS NOT NULL AND c.state='running' "
                  "FOR UPDATE OF s;",
            case exec(T, Sql, []) of
                {ok, Rows} ->
                    Recovered = lists:foldl(fun(Row, Acc) ->
                        recover_orphan_row(T, Row, Acc)
                    end, [], Rows),
                    {ok, lists:reverse(Recovered)};
                {error, Reason} -> {error, Reason};
                Error -> Error
            end
        end)
    end).

recover_orphan_row(T, [AgentId, CallId, RunId, CardId, SessionId], Acc) ->
    case session_revoked(T, SessionId) of
        true ->
            %% The caller's session was stopped while the worker owned the slot:
            %% the orphan can never commit, it is cancelled, not rolled back.
            {ok, _} = cancel_call(T, CallId, RunId, CardId),
            [CallId | Acc];
        false ->
            case RunId of
                <<>> -> ok;
                _ ->
                    {ok, _} = exec(T, "UPDATE runs SET state='rolled_back' "
                                      "WHERE run_id=$1 AND state='running';",
                                   [hp(RunId)]),
                    {ok, _} = exec(T, "UPDATE reservations SET state='released' "
                                      "WHERE run_id=$1 AND state='held';",
                                   [hp(RunId)]),
                    {ok, _} = exec(T, "UPDATE queue SET state='cancelled' "
                                      "WHERE run_id=$1 AND state='queued';",
                                   [hp(RunId)])
            end,
            {ok, _} = exec(T, "UPDATE calls SET state='rolled_back' "
                              "WHERE call_id=$1 AND state='running';",
                           [hp(CallId)]),
            {ok, _} = exec(T, "UPDATE slots SET active_call_id=NULL, version=version+1 "
                              "WHERE agent_id=$1 AND active_call_id=$2;",
                           [hp(AgentId), hp(CallId)]),
            case CardId of
                <<>> -> ok;
                _ ->
                    {ok, _} = exec(T, "UPDATE cards SET state='todo', current_run_id=NULL "
                                      "WHERE card_id=$1 AND state='in_progress';",
                                   [hp(CardId)]),
                    record_shared(T, CardId, <<"call.rolled_back">>, CallId)
            end,
            [CallId | Acc]
    end.

simultaneous_asks(A, SA, B, SB, Q1, K1, Q2, K2) ->
    Gate = filename:join("/tmp", "handoff-gate-" ++ os:getpid()
                         ++ "-" ++ integer_to_list(erlang:unique_integer([positive]))),
    ok = file:make_dir(Gate),
    true = os:putenv("HANDOFF_ADMIT_GATE", Gate),
    Parent = self(),
    P1 = spawn(fun() ->
        race_participant(A, SA, B, SB, Q1, K1, first, Parent)
    end),
    P2 = spawn(fun() ->
        race_participant(A, SA, B, SB, Q2, K2, second, Parent)
    end),
    case collect_ready(Parent, [first, second], [P1, P2]) of
        ready ->
            P1 ! {go, first},
            P2 ! {go, second};
        _ -> ok
    end,
    _Entered = wait_file(filename:join(Gate, "entered"), 500),
    Blocked = wait_blocked(200),
    ok = file:write_file(filename:join(Gate, "release"), <<"1">>),
    R1 = collect_done(Parent, first),
    R2 = collect_done(Parent, second),
    true = os:putenv("HANDOFF_ADMIT_GATE", ""),
    catch file:del_dir_r(Gate),
    {ask_race, Blocked, normalize_ask(R1), normalize_ask(R2)}.

race_participant(A, SA, B, SB, Q, K, Tag, Parent) ->
    Parent ! {race_ready, Tag, self()},
    receive
        {go, Tag} ->
            R = try exchange:ask(A, SA, B, SB,
                                 {ask_request, Q, K, <<>>, <<>>})
                catch _:_ -> {error, unavailable}
                end,
            Parent ! {race_done, Tag, normalize_ask(R)};
        _ ->
            Parent ! {race_done, Tag, {error, unavailable}}
    after 5000 ->
        Parent ! {race_done, Tag, {error, unavailable}}
    end.

collect_ready(Parent, [Tag | Rest], Pids) ->
    receive
        {race_ready, Tag, _Pid} -> collect_ready(Parent, Rest, Pids)
    after 5000 ->
        lists:foreach(fun(Pid) -> exit(Pid, kill) end, Pids),
        timeout
    end;
collect_ready(_Parent, [], _Pids) -> ready.

collect_done(_Parent, Tag) ->
    receive
        {race_done, Tag, R} -> R
    after 30000 -> {error, unavailable}
    end.

wait_file(_Path, 0) -> false;
wait_file(Path, N) ->
    case filelib:is_file(Path) of
        true -> true;
        false -> timer:sleep(10), wait_file(Path, N - 1)
    end.

normalize_ask({ok, {answer, Bin}}) -> {ok, {answer, Bin}};
normalize_ask({error, Atom}) when is_atom(Atom) -> {error, Atom};
normalize_ask({'EXIT', _}) -> {error, unavailable};
normalize_ask(_) -> {error, unavailable}.

with_locked_execution(A, SA, B, SB, Question, Key, ProbeFun) ->
    with_db(fun(P) ->
        {ok, _} = exec(P, "BEGIN;", []),
        {ok, _} = exec(P, "LOCK TABLE planner_steps IN ACCESS EXCLUSIVE MODE;", []),
        Parent = self(),
        spawn(fun() ->
            Parent ! {locked_first,
                      (catch exchange:ask(A, SA, B, SB,
                          {ask_request, Question, Key, <<>>, <<>>}))}
        end),
        _ = wait_blocked(500),
        Ref = make_ref(),
        ProbePid = spawn(fun() ->
            try ProbeFun() of
                V -> Parent ! {Ref, {ok, V}}
            catch Class:Reason ->
                Parent ! {Ref, {error, {Class, Reason}}}
            end
        end),
        Probe = receive
            {Ref, {ok, V}} -> {ok, V};
            {Ref, {error, _}} -> {error, <<"probe_failed">>}
        after 10000 ->
            exit(ProbePid, kill),
            {error, <<"probe_timeout">>}
        end,
        {ok, _} = exec(P, "ROLLBACK;", []),
        R1 = receive
            {locked_first, R} -> R
        after 30000 -> {error, unavailable}
        end,
        {normalize_ask(R1), Probe}
    end).

valid_field(Bin) ->
    not lists:any(fun(C) -> C < 32 orelse C =:= 92 orelse C =:= 127 end,
                  binary_to_list(Bin)).

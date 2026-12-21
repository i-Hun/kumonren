-module(citations_ffi).
-export([resolve/5]).

resolve(Citation, NameA, TextA, NameB, TextB) ->
    case binary:split(Citation, <<"#">>) of
        [File, Pointer] when File =/= <<>> ->
            Text = document(File, NameA, TextA, NameB, TextB),
            case Text of
                none -> {error, invalid_citation};
                Doc -> navigate(Doc, File, Pointer)
            end;
        _ -> {error, invalid_citation}
    end.

document(File, NameA, TextA, NameB, TextB) ->
    case File of
        NameA -> decode(TextA);
        NameB -> decode(TextB);
        _ -> none
    end.

decode(Text) ->
    try json:decode(Text) of
        Term -> {ok, Term}
    catch _:_ -> none
    end.

navigate({ok, Term}, File, Pointer) ->
    case tokens(Pointer) of
        {ok, []} -> {error, invalid_citation};
        {ok, Tokens} ->
            case walk(Term, Tokens) of
                {ok, Value} when is_integer(Value) ->
                    {ok, {File, Value}};
                _ -> {error, invalid_citation}
            end;
        error -> {error, invalid_citation}
    end;
navigate(_, _, _) -> {error, invalid_citation}.

tokens(<<>>) -> {ok, []};
tokens(Pointer) ->
    case binary:first(Pointer) of
        $/ ->
            Parts = binary:split(Pointer, <<"/">>, [global]),
            case Parts of
                [<<>> | Rest] ->
                    {ok, [unescape(Part) || Part <- Rest]};
                _ -> error
            end;
        _ -> error
    end.

unescape(Token) ->
    B1 = binary:replace(Token, <<"~1">>, <<"/">>, [global]),
    binary:replace(B1, <<"~0">>, <<"~">>, [global]).

walk(Value, []) -> {ok, Value};
walk(Value, [Token | Rest]) when is_map(Value) ->
    case maps:get(Token, Value, undefined) of
        undefined -> error;
        Next -> walk(Next, Rest)
    end;
walk(Value, [Token | Rest]) when is_list(Value) ->
    case decimal(Token) of
        {ok, Index} when Index >= 0, Index < length(Value) ->
            walk(lists:nth(Index + 1, Value), Rest);
        _ -> error
    end;
walk(_, _) -> error.

decimal(Token) ->
    case Token of
        <<>> -> error;
        _ ->
            case lists:all(fun(C) -> C >= $0 andalso C =< $9 end,
                           binary_to_list(Token)) of
                false -> error;
                true ->
                    case Token of
                        <<"0">> -> {ok, 0};
                        <<"0", _/binary>> -> error;
                        _ -> {ok, binary_to_integer(Token)}
                    end
            end
    end.

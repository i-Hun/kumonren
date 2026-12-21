-module(mutation_ffi).
-export([active/1]).

active(Name) when is_binary(Name) ->
    case os:getenv("I2_MUTATION") of
        false -> false;
        "" -> false;
        Value -> Value =:= binary_to_list(Name)
    end;
active(_) -> false.

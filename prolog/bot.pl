:- encoding(utf8).
:- use_module(library(http/json)).
:- use_module(library(socket)).
:- use_module(library(readutil)).
:- use_module(library(time)).
:- use_module(library(apply)).
:- use_module(game).
:- initialization(main, main).

main :- current_prolog_flag(argv, Args), main(Args).

main([PortAtom, Secret]) :-
    atom_number(PortAtom,Port), tcp_socket(Socket),
    setup_call_cleanup(tcp_connect(Socket, '127.0.0.1':Port, Stream),
        serve(Stream,Secret), close(Stream)).
main(_) :- halt(2).

serve(Stream, Secret) :-
    stream_pair(Stream, In, Out),
    set_stream(In,encoding(utf8)), set_stream(Out,encoding(utf8)),
    send(Out, _{type:botHello,secret:Secret}),
    loop(In,Out).

send(Out, Dict) :- json_write_dict(Out,Dict,[width(0)]), nl(Out), flush_output(Out).

loop(In,Out) :-
    read_line_to_string(In,Line),
    ( Line==end_of_file -> true
    ; atom_json_dict(Line,D,[value_string_as(atom)]),
      ( D.type==think ->
        ( catch(compute(D,Action), _, fail) ->
          send(Out, _{type:botResult,job:D.job,action:Action})
        ; send(Out, _{type:botResult,job:D.job})
        )
      ; true
      ),
      loop(In,Out)
    ).

compute(D,Action) :-
    decode_state(D.state,State),
    ( get_dict(history,D,History) -> maplist(decode_state,History,Recent) ; Recent=[] ),
    ( catch(call_with_time_limit(3, best_action(State,Recent,Move)), time_limit_exceeded, fail) ->
      true
    ; quick_action(State,Recent,Move)
    ),
    encode_action(Move,Action).

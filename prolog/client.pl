:- encoding(utf8).
:- use_module(library(http/json)).
:- use_module(library(socket)).
:- use_module(library(readutil)).
:- use_module(library(lists)).
:- dynamic ticket/3, snapshot/1.
:- initialization(main, main).

main :- current_prolog_flag(argv, Args), main(Args).

main(Args) :-
    ( Args=[Host,PortAtom] -> atom_number(PortAtom,Port)
    ; Args=[] -> Host=localhost, Port=5000
    ; format(user_error,'Usage: swipl -q -s prolog/client.pl -- HOST PORT~n',[]), halt(2)
    ),
    tcp_socket(Socket),
    setup_call_cleanup(tcp_connect(Socket,Host:Port,Stream),session(Stream),close(Stream)).

session(Stream) :-
    stream_pair(Stream,In,Out),
    set_stream(In,encoding(utf8)), set_stream(Out,encoding(utf8)),
    setup_call_cleanup(thread_create(receive(In),Reader,[]),
        (help, prompt_loop(Out)),
        (catch(thread_signal(Reader,throw(client_closed)),_,true), thread_join(Reader,_))).

help :-
    writeln('create | solo | join CODE | resume CODE TOKEN | leave'),
    writeln('move X Y | wall h X Y | wall v X Y | board | help | quit'),
    writeln('Coordinates are zero-based. X runs left to right, Y top to bottom.').

prompt_loop(Out) :-
    read_line_to_string(user_input,Line),
    ( Line==end_of_file -> true
    ; split_string(Line," \t"," \t",Words),
      ( Words==["quit"] -> true
      ; ( catch(command(Words,Out),error(E,_),print_message(error,E)) -> true
        ; writeln('Unknown command or invalid arguments. Type help.')
        ),
        prompt_loop(Out)
      )
    ).

command(["help"],_) :- help.
command(["board"],_) :-
    ( snapshot(State) -> print_board(State.board) ; writeln('Join or create a room first.') ).
command(["create"],Out) :- send(Out, _{type:create,mode:online}).
command(["solo"],Out) :- send(Out, _{type:create,mode:solo}).
command(["join",Room],Out) :- send(Out, _{type:join,room:Room}).
command(["resume",Room,Token],Out) :- send(Out, _{type:join,room:Room,token:Token}).
command(["leave"],Out) :- send(Out, _{type:leave}), retractall(snapshot(_)), retractall(ticket(_,_,_)).
command(["move",X,Y],Out) :-
    number_string(A,X), number_string(B,Y), act(Out, _{type:move,x:A,y:B}).
command(["wall",D,X,Y],Out) :-
    memberchk(D,["h","v"]), number_string(A,X), number_string(B,Y),
    act(Out, _{type:wall,dir:D,x:A,y:B}).

act(Out,Action) :-
    ( snapshot(State) -> send(Out, _{type:act,revision:State.revision,action:Action})
    ; writeln('Join or create a room first.')
    ).

send(Out,D) :- json_write_dict(Out,D,[width(0)]), nl(Out), flush_output(Out).

receive(In) :-
    catch(read_updates(In), client_closed, true).
read_updates(In) :-
    read_line_to_string(In,Line),
    ( Line==end_of_file -> writeln('Server closed the connection. Enter quit to exit.')
    ; atom_json_dict(Line,D,[value_string_as(atom)]),
      update(D), flush_output, read_updates(In)
    ).

update(D) :-
    ( D.type==joined ->
      retractall(ticket(_,_,_)), assertz(ticket(D.room,D.seat,D.token)),
      format('Room ~w, seat ~w. Reconnect token: ~w~n',[D.room,D.seat,D.token])
    ; D.type==state ->
      retractall(snapshot(_)), assertz(snapshot(D)),
      format('Room ~w | revision ~w | active ~w | busy ~w~n',[D.room,D.revision,D.active,D.busy]),
      print_board(D.board)
    ; D.type==error -> format('Rejected: ~w~n',[D.code])
    ; true
    ).

print_board(Board) :-
    format('Turn: ~w | walls: ~w / ~w | winner: ~w~n',
           [Board.turn,Board.northWalls,Board.southWalls,Board.winner]),
    format('   0 1 2 3 4 5 6 7 8~n',[]),
    forall(between(0,8,Y),
           (format('~w  ',[Y]), forall(between(0,8,X),print_cell(Board,X,Y)), nl)),
    format('Walls: ~w~n',[Board.walls]), format('Legal steps: ~w~n',[Board.moves]).

print_cell(Board,X,Y) :-
    ( Board.north.x=:=X, Board.north.y=:=Y -> write('N ')
    ; Board.south.x=:=X, Board.south.y=:=Y -> write('S ')
    ; between(3,5,X), memberchk(Y,[0,8]) -> write('= ')
    ; write('. ')
    ).

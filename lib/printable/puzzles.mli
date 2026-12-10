(** The seeded puzzle generators of printables (6.6). Each checks its own result, so a puzzle a
    buyer cannot solve never reaches a page; the same arguments give the same puzzle everywhere. *)

type result = (Lfm_tmpl.Value.t, string * string) Stdlib.result

val bingo : string list -> count:int -> size:int -> free:bool -> seed:int -> result
(** [{cards: [{number, rows}], calls, first_win}]: [count] unique cards of [size]×[size] items, each
    item on about as many cards as any other, the free centre as [""]; [first_win] is the median
    call that completes the first line, from simulated games. *)

val wordsearch : lang:string -> string list -> size:int -> difficulty:string -> seed:int -> result
(** [{rows: [[{letter, hit}]], words, found: [{word, row, column, cells, backwards}]}]: every word
    reads exactly once in all eight directions; [hit] marks the answer key. *)

val sudoku : difficulty:string -> seed:int -> result
(** [{puzzle, solution, clues}]: 9×9 rows of numbers, [0] for an empty cell, exactly one solution.
*)

val maze : width:int -> height:int -> seed:int -> result
(** [{width, height, svg, solved}]: a perfect maze (one path between any two cells) from the top
    left to the bottom right, drawn as SVG markup with and without its solution. *)

val bingo_shape : Lfm_tmpl.Shape.t
val wordsearch_shape : Lfm_tmpl.Shape.t
val sudoku_shape : Lfm_tmpl.Shape.t
val maze_shape : Lfm_tmpl.Shape.t

(** The program: parse, run, render, exit code. The only place that knows argv and exit codes. *)

val main : string list -> int
(** Runs lfm with the arguments after the program name, flushes its output, and returns the exit
    code: 3 when the output could not be written. *)

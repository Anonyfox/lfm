(** How a command answers: one report, as text for people or as JSON, and the exit code it decides.
*)

val broken_pipe : exn -> bool
(** A reader that went away (lfm compile | head): not an error. *)

val emit :
  ?body:(Lfm_tty.Tty.caps -> string) ->
  ?stream:[ `Stdout | `Stderr ] ->
  json:bool ->
  Lfm_base.Report.t ->
  unit
(** The report: JSON on stdout, or text for people on [stream] (default stdout). *)

val quietly : (unit -> unit) -> unit
(** Output a reader may have stopped reading: a broken pipe is dropped, the exit code stands. *)

val exit_code : strict:bool -> Lfm_base.Report.t -> int
(** 2 for a command-line mistake, whichever command found it; otherwise the report decides. *)

val print_report :
  ?body:(Lfm_tty.Tty.caps -> string) -> json:bool -> strict:bool -> Lfm_base.Report.t -> int
(** {!emit} quietly, then {!exit_code}. *)

val failed : string -> Lfm_base.Diagnostic.t list -> string -> Lfm_base.Report.t
(** [failed command findings next]: a report of findings alone. *)

val profile : Args.parsed -> string option * Lfm_base.Diagnostic.t list
(** [--profile NAME], or the usage finding for a name that cannot be a profile's. *)

val lines : string list -> Lfm_tty.Tty.caps -> string
(** A body of indented lines. *)

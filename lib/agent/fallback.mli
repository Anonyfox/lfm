(** Whole-site feedback where dev cannot run. *)
val cursor_file : string -> string -> string -> string
(** The cursor file for this site, harness and session. *)

val check :
  par:Lfm_par.t ->
  wait:float ->
  borrowed:bool ->
  printed:bool ->
  stop:bool ->
  root:string ->
  file:string option ->
  harness:string ->
  session:string ->
  string
(** The difference or Stop reason for the whole site, empty when quiet. [file] is [None] for an
    unnamed write. [borrowed] checks under a running terminal's lock. *)

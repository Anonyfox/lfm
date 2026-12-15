open Lfm_base
(** The text shared by the live session and whole-site fallback. *)

val identify : unit -> Diagnostic.t -> string
(** Identify findings by rule, source and excerpt, reading each source at most once per run. *)

val where : string -> Diagnostic.t -> string
(** The finding’s location relative to the project, empty for a site-wide finding. *)

val early : ?drawing:string list -> string -> Diagnostic.t -> int -> string
(** First owned error with the count left to check and any frames already known to be changing. *)

val gate :
  root:string ->
  name:string ->
  errors:Diagnostic.t list ->
  phase:string ->
  next:string ->
  string option
(** The reason to block this turn. [None] when the work can finish. *)

val difference :
  root:string ->
  name:string ->
  ms:float ->
  errors:int ->
  warnings:int ->
  fresh:Diagnostic.t list ->
  fixed:int ->
  tick:bool ->
  notes:string list ->
  string
(** The new or fixed findings, progress or clean tick. Empty when nothing changed. *)

val cap : string -> string
(** Keep the answer within the hook’s text budget. *)

val append : string -> string -> string
(** Add a final line, reserving room for it within the answer budget. *)

val frames : string list -> string -> string
(** Name the first changed page's PNGs and count any others. Empty lists leave the answer alone. *)

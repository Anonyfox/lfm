open Lfm_base
(** The text shared by the live session and whole-site fallback. *)

val identify : unit -> Diagnostic.t -> string
(** Identify findings by rule, source and excerpt, reading each source at most once per run. *)

val where : string -> Diagnostic.t -> string
(** The finding’s location relative to the project, empty for a site-wide finding. *)

val early : string -> Diagnostic.t -> int -> string
(** First owned error while other pages are still being checked. *)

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

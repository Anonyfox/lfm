(** A compile's verdict (section 8): what the sources with one digest compile to, stored per digest
    in the state directory (the newest few) and announced on the event stream. *)

type score = {
  path : string;  (** The page's path, ["/pricing"]. *)
  intensity : Lfm_base.Intensity.t;
  performance : int option;  (** Lighthouse's four scores, 0–100; [None] where not judged. *)
  accessibility : int option;
  best_practices : int option;
  seo : int option;
}
(** A page as /_dev/ lists it. *)

type t = {
  digest : string;  (** The sources it is the verdict of. *)
  pages : int;
  ms : float;  (** How long the compile took. *)
  findings : Lfm_base.Diagnostic.t list;
  published : bool;
  time : float;  (** When it was made, seconds since the epoch. *)
  next : string;  (** The next step, as lfm compile says it. *)
  progress : string;  (** The research a page in the research phase has, or [""]. *)
  unfinished : string;
      (** The earliest phase a page is still in (research, design, implementation), or [""] once
          every page is built: the Stop gate holds a turn to it. *)
  scores : score list;  (** Each page compiled, with its Lighthouse scores and intensity. *)
}

val errors : t -> int
(** Number of errors. *)

val warnings : t -> int
(** Number of warnings. *)

val to_json : t -> Lfm_base.Json.t
(** The verdict on disk and on the local socket. *)

val of_json : Lfm_base.Json.t -> t option
(** The stored verdict, or [None] for malformed or obsolete records. *)

val event : t -> Lfm_base.Json.t
(** A single event for the journal and [agent wait]. *)

val find : string -> string -> t option
(** [find root digest]: the stored verdict of those sources, if any. *)

val latest : string -> t option
(** The newest verdict stored for the project at [root]. *)

val store : string -> t -> unit
(** Stores a verdict; only the newest few are kept. *)

val events : string -> string
(** The event stream's file: one JSON line per compile, rotated at a fixed size. *)

val append : string -> t -> unit
(** One line for this verdict on the event stream. *)

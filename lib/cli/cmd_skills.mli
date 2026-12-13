(** [lfm skills [topic]] and [lfm skills install [dir]] (section 11). *)

val run : json:bool -> Spec.skills -> Args.parsed -> int

val for_new_page : string -> (string * bool) list
(** The skills installed into a new page's folder, where its agent loads them, as lfm init does:
    each folder's line for the report, and whether it was written. *)

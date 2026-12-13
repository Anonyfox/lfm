(** How lfm writes counts and places for people and agents: one spelling for the hook, the reports
    and the commands. (Its natural home is [lfm_base]; it lives here, below every library that
    prints, until that move.) *)

val plural : int -> string -> string
(** ["1 error"], ["2 errors"], ["1,200 words"] ({!Numbers.count}). *)

val relative : ?root:string -> string -> string
(** A path relative to [root] (default: the working folder) when it lies inside it, however the
    folder is spelled: as given, or through its links (macOS's /var is /private/var). Otherwise the
    path as given, without a leading ["./"]. *)

val where : ?root:string -> ?line:int -> string -> string
(** ["page.html:12"]: the file {!relative} to [root], with its line when there is one. *)

(** The agent state directory of a site (section 8, C3):
    [$XDG_STATE_HOME/lfm/<digest of its real path>/], a few hundred KB at most, never needed. *)

val root : Lfm_site.Discover.project -> string
(** The folder a project is: its site's root, or the standalone page's folder. *)

val dir : string -> string
(** The state directory of the project at this root, made when missing. *)

val file : string -> string -> string
(** A file in it. *)

val append : string -> string -> string -> unit
(** [append root name line] adds a line to a log in it, rotated at 256 KB (one older file kept). *)

val shared : string -> string
(** A path in the state shared by every site ([$XDG_STATE_HOME/lfm/<name>]); nothing is made. *)

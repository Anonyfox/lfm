type t
(** Pages reached through a live build’s graph of reads. *)

val create : ?previous:t -> string -> Lfm_site.Discover.project option -> Lfm_base.Stage.trace -> t
(** The site’s pages and their recorded inputs. Discovery failures have no project. *)

val page : t -> string -> string option
(** The page containing this absolute path, or [None] outside page folders. *)

val own : t -> string -> string option
(** The page whose own source this is, or [None] for shared and supporting files. *)

val verified : t -> string -> bool
(** Whether this page needed a fresh verification in the run. *)

val recorded : t -> string -> bool
(** Whether a stage read this input or recorded an edge to it. *)

val reaches : t -> string -> string list
(** The paths of pages depending on this file, including its own page. *)

val related : t -> Lfm_base.Diagnostic.t -> string list
(** The pages named by a finding, including the other side of a site rule. *)

val changed : t -> string list
(** Compare recorded reads with disk and return the paths that differ. *)

val stamp : t -> string -> Lfm_base.Fs.stamp option option
(** The last recorded lookup for a file. [Some None] means absent, [None] means unknown. *)

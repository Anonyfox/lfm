open Lfm_base
(** The facts a harness supplies in a hook payload. *)

val field : string list -> Json.t -> Json.t option
(** The value at this path, or [None] when absent. *)

val str : string list -> Json.t -> string option
(** Nonempty text at this path, or [None] for another value or no value. *)

val cwd : Json.t -> string
(** The tool’s working folder, defaulting to the hook’s. *)

val session : Json.t -> string
(** The reported session, or one anonymous identity per working folder. *)

val lease : string -> string -> string
(** A session key scoped to its harness. *)

val environment : unit -> string option
(** The calling command’s session key, or [None] if its harness did not export one. *)

val call : Json.t -> string
(** The tool call id, empty for an unnumbered call. *)

val root_of : string -> string option
(** The enclosing site, or [None] outside a project. *)

val targets : string -> string list * string list * bool
(** The named edits, distinct sites and whether the tool ran [lfm compile]. Shell paths select sites
    but do not claim edits. *)

val input : unit -> string
(** The piped payload, shared by startup and the command. Empty at a terminal. *)

val lifecycle : Json.t -> [ `Start | `End | `Pre | `Tool ]
(** The harness event, defaulting to a completed tool call. *)

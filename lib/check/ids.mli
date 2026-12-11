(** Element ids and the links to them, judged once for every medium: a page's [html.ids] and
    [links.fragments], a printable's [printable.refs]. *)

type seen
(** The ids met so far in one document. *)

val seen : unit -> seen

val short : string -> string
(** An id as a finding names it: its first 60 bytes. *)

val add : seen -> string -> (string * string) option
(** Records an id; [Some (message, fix)] when it is empty, holds white space or came before. *)

val has : seen -> string -> bool
(** Whether a fragment finds an id met so far: as written, or percent-decoded as browsers try it
    next ([#caf%C3%A9] finds [id="café"]). *)

val finds : (string, _) Hashtbl.t -> string -> bool
(** {!has} for a table of ids built elsewhere. *)

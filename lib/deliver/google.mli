(** Google's editors, whose shared masters buyers copy with one click: the copy link for a master's
    address. *)

type app = Docs | Sheets | Slides

val name : app -> string
(** [Google Docs], [Google Sheets], [Google Slides]. *)

val copy_link : app -> string -> string option
(** [https://docs.google.com/<kind>/d/<id>/copy] for the address of one of [app]'s documents, with
    or without [/edit] and anything after the id; [None] for anything else. *)

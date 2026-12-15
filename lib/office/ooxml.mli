(** XML shared by the Word and PowerPoint package writers. *)

val decl : string
(** The UTF-8 declaration, including its trailing newline. *)

val add_esc : Buffer.t -> string -> unit
(** Append a text or attribute value. Escape both quotes numerically and omit C0 controls other than
    tab, line feed and carriage return. *)

val esc : string -> string
(** The bytes {!add_esc} would append. *)

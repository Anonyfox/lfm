(** XML as Office parts need it: escaping for the writer, and a small strict reader for the package
    checks, which re-read every written part as an outside parser would (well-formed, entities
    known, one root). Namespace prefixes are kept in names; {!local} drops them. *)

val escape : string -> string
(** Text or an attribute value: ampersands, angle brackets and double quotes escaped, characters XML
    1.0 cannot hold dropped. *)

val add_escaped : Buffer.t -> string -> unit
(** {!escape} into a buffer. *)

val excel_text : string -> string
(** A cell's text as SpreadsheetML stores it: {!escape}d, control characters as [_xHHHH_], and an
    underscore that would read as such an escape as [_x005F_]. *)

type node = Element of element | Text of string
and element = { name : string; attrs : (string * string) list; children : node list }

val read : string -> (element, string) result
(** The root element of a document, or why it is not well-formed. *)

val local : string -> string
(** A name without its namespace prefix. *)

val attr : element -> string -> string option

val elements : element -> element list
(** The child elements. *)

val find : element -> string -> element option
(** The first child element with this local name. *)

val find_all : element -> string -> element list

val text : element -> string
(** The element's text, its descendants' joined. *)

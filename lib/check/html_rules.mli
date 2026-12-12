(** The html family: the document's frame, the content model, IDs, references between elements,
    embedded JSON. *)

val checks : Check.t list

val applies : Dom.t -> int -> string -> bool
(** A native ID reference ([form], [list], [for], [headers], [commandfor], [popovertarget]) means
    something on this element; ARIA references apply everywhere. *)

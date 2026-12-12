(** /_dev/frames/: every page painted whole and as a visitor scrolls it, at phone, tablet and
    desktop width, kept in memory by what the frames show (the page's bytes and the files it loads),
    so a compile that left a page alone paints nothing again. Nothing is written to disk. *)

val view : output:string -> pages:string list -> string -> (string, string) result
(** The frames page of the page served at this path from [output], painted now where stale, with a
    list of [pages] to move between; [Error] is the page that says the path is no page. *)

val shot : path:string -> width:int -> int -> string option
(** Frame [k] at a width, as a JPEG, from what the page's view painted. *)

val full : path:string -> width:int -> string option
(** The whole page at a width, as a JPEG, from what the page's view painted. *)

(** The folder a deliverable's files are served from: unlisted and unguessable when they are paid
    for, the only lock on them; readable when they are free. *)

val min_length : int
(** 16. *)

val valid : string -> bool
(** Lowercase letters, digits and single hyphens, starting and ending with a letter or digit, at
    least {!min_length} long. *)

val readable : string -> bool
(** A freebie's public folder: words of lowercase letters and digits joined by single hyphens, at
    least two characters each, in one or more segments joined by [/]. *)

val suggest : page:string -> string -> string
(** A readable folder for a page's free [kind]: [<last segment of the page>-<kind>], or
    [free-<kind>] at the site's root. *)

val fresh : unit -> string
(** A new path of 24 characters, unguessable: letters and digits that cannot be misread. *)

(** String searches the standard library lacks. *)

val find : ?from:int -> string -> string -> int option
(** [find s sub]: the index of the first [sub] in [s] at or after [from] (default 0; a negative
    [from] counts as 0). Linear in both strings, whatever their content. *)

val replace_all : string -> sub:string -> by:string -> string
(** Every non-overlapping [sub], left to right, replaced; linear in both strings. [sub] is not
    empty. *)

val contains : string -> string -> bool
(** [contains s sub]; the empty string is in every string. *)

val shell : string -> string
(** A word as a command to copy should hold it: as it is when the shell reads it unchanged
    ([page.html], [h1], [.cta]), else in single quotes ([main > p], [#signup]). *)

val quote : string -> string
(** A string in double quotes for a message: quotes, backslashes and control characters escaped,
    every other character (non-ASCII included) as it is. *)

val is_space : char -> bool
(** ASCII whitespace as HTML and templates read it: space, tab, LF, FF, CR. *)

val words : string -> string list
(** The tokens between runs of HTML's white space (space, tab, line feed, form feed, return): class
    lists, [rel] values, accessible names. *)

val squash : string -> string
(** Runs of HTML white space as one space, trimmed; the string itself when already so. *)

val drop_prefix : prefix:string -> string -> string option
(** [s] without [prefix], when it starts with it. *)

val at : string -> int -> string -> bool
(** [at s pos sub]: [sub] occurs in [s] at [pos], without copying. *)

val at_ci : string -> int -> string -> bool
(** {!at}, ignoring ASCII case. *)

val equal_ci : string -> string -> bool
(** [String.equal], ignoring ASCII case; allocates nothing. *)

val starts_with_ci : prefix:string -> string -> bool
(** [String.starts_with], ignoring ASCII case. *)

val strip_bom : string -> string
(** Without a leading UTF-8 byte order mark, which is not content. *)

val natural : string -> int option
(** HTML's valid non-negative integer, white space around it allowed: ASCII digits only, so not
    [0x40], [+5], [1_0] or [-1] as OCaml's integer reading would take them; [None] past nine digits.
*)

val one_of : string -> string list -> bool
(** [s] is one of the strings: {!List.mem} without polymorphic comparison, for the checks' hot
    paths. *)

val list_and : string list -> string
(** A list as a sentence names it: "a", "a and b", "a, b and c". *)

val list_or : string list -> string
(** The choices: "a", "a or b", "a, b or c". *)

(** Where the JS or CSS read so far has left off (5.5): in code, or inside a string, a template
    literal, a regular expression or a comment. A template value may only be printed in code. *)

type lang = Lfm_html.Html.lang = Js | Css

val tag : lang -> string
(** The element that holds the language in HTML: ["script"] or ["style"]. *)

type where =
  | In_code
  | In_rule  (** CSS outside a declaration's value: a selector, an at-rule, between declarations *)
  | In_unsure
      (** JS on a line whose "/" could be a regex or a division (after "}", of, yield, await, let) *)
  | In_string
  | In_template
  | In_regex
  | In_comment

type t

val create : ?declarations:bool -> lang:lang -> unit -> t
(** A tracker at the start of a script ([Js]) or a stylesheet ([Css]); with [declarations], of a
    style attribute's declarations. CSS has no template literals, regular expressions or line
    comments. *)

val reset : t -> unit
val step : t -> char -> unit
val feed : t -> string -> unit

val value : t -> unit
(** A printed value (a literal) sits here: what follows reads as after a value. *)

val where : t -> where
(** Where a value printed now would land. In CSS, code is [In_code] only inside a declaration's
    value. *)

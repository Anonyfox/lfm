(** The start guide a download ships ([Start here.pdf]): one page or two in the Look, its sizes from
    the Look's metrics on the guide's paper, printed by lfm's paginator. Each kind writes its
    sections; the page around them, its style and its print are this module's. *)

type section =
  | Items of string * string list  (** A heading and its list. *)
  | Text of string * string  (** A heading and a paragraph. *)
  | Buttons of (string * string) list
      (** Links buyers follow, each a button with its text and its address printed below. *)

val html :
  theme:Theme.t ->
  fonts:Fonts.t ->
  paper:Paper.t ->
  lang:string ->
  kicker:string ->
  title:string ->
  footer:string ->
  section list ->
  string
(** The guide's page: [kicker] above the product's [title], the sections, and [footer] (none when
    [""]); text escaped. *)

val footer : seller:string -> version:string -> string -> string
(** [footer ~seller ~version word]: "Seller · Version 2027.1", parts left out when empty; [word] is
    the language's "Version". *)

val print :
  ?par:Lfm_par.t ->
  theme:Theme.t ->
  fonts:Fonts.t ->
  dir:string ->
  title:string ->
  author:string ->
  (string * Paper.t * string) list ->
  ((string * int) list, string) result
(** Each (language, paper, HTML) printed with 18 mm margins on every side: the PDFs and their page
    counts, in order, or the first error. [dir]: where the pages' relative files resolve. *)

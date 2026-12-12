(** The book's cover (rewrite/book.md §7): images/cover.jpg or .png, checked as stores take it,
    passed on as the store cover, and laid out as the paperback's one-piece cover: back, spine and
    front with bleed, the spine as wide as the printer's formula makes it for the page count. *)

val find : string -> (string * string) option
(** The book folder's cover: its name under images/ and its path. *)

val probe : string -> (string * Lfm_native.Image.info, string) result
(** The cover's bytes and its format and size. *)

val check :
  shown:string ->
  trim:float * float ->
  paperback:bool ->
  (string * (Lfm_native.Image.info, string) result) option ->
  Lfm_base.Diagnostic.t list
(** [book.cover]: none, unreadable or under 1000 by 1600 pixels is an error; under 1600 by 2560, far
    from the 1:1.6 shape, or under 300 dpi on a [paperback]'s front panel at [trim] (points) is a
    warning. [shown]: the file the findings point at. *)

val store : string -> Lfm_native.Image.info -> string -> (string, string) result
(** The store cover from the cover at the path with its info and bytes: those bytes when they are an
    RGB JPEG of at most 5 MB, otherwise encoded as one. *)

val spine : string -> int -> float
(** The spine width in inches for a formula ([kdp]: white paper; [lulu]) and a page count. *)

val wrap :
  lang:string ->
  title:string ->
  author:string ->
  back:string ->
  trim:float * float ->
  pages:int ->
  formula:string ->
  cover:string ->
  base:string ->
  css:string ->
  (string * float, string) result
(** The one-piece paperback cover as a one-page PDF, and its spine width in inches. [back]: the
    listing's back cover text (Markdown paragraphs); [cover]: the cover's name under images/ in
    [base], the book folder; [css]: book.css, which styles [.wrap], [.back] and [.spine]. *)

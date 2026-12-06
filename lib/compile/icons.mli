(** Favicons from one source (6.2): the set a source yields, the web manifest, the link tags a page
    is missing, and the identicon used when no icon is given. *)

type size =
  | Ico of int  (** [favicon.ico]: one PNG inside an ICO. *)
  | Png of int  (** A manifest icon. *)
  | Apple of int  (** The apple-touch icon, on an opaque background. *)
  | Maskable of int  (** The maskable manifest icon: padded into the safe zone, opaque. *)

val set : size list
(** ICO 32, apple-touch 180, manifest 192 and 512, maskable 512. *)

val px : size -> int
val label : size -> string

val identicon : string -> string
(** An SVG icon from a seed (the site's URL): a mirrored 5×5 grid, distinct per site. *)

val manifest : name:string -> icons:(string * int * bool) list -> string
(** The web manifest; icons as (URL, size, maskable). *)

val declared : Lfm_tmpl.Html.node list -> string -> bool
(** Whether the tree has a [<link>] with this rel token. *)

val links :
  has:(string -> bool) ->
  authored_svg:bool ->
  ico:string ->
  svg:string option ->
  apple:string ->
  manifest:string ->
  Lfm_tmpl.Html.node list
(** The icon links a page is missing; authored ones are never doubled. *)

val title : Lfm_tmpl.Html.node list -> string option
(** The text of the page's [<title>]. *)

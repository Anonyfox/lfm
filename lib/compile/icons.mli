(** Favicons from one source (6.2): the set a source yields, the web manifest, the link tags a page
    is missing, and the identicon used when no icon is given. *)

type size =
  | Ico of int  (** [favicon.ico]: one PNG inside an ICO. *)
  | Png of int  (** A manifest icon. *)
  | Apple of int  (** The apple-touch icon, on an opaque background. *)
  | Maskable of int  (** The maskable manifest icon: padded into the safe zone, opaque. *)

type 'a set = { ico : 'a; apple : 'a; png192 : 'a; png512 : 'a; maskable : 'a }
(** What one icon source yields, one field per file. *)

val sizes : size set
(** ICO 32, apple-touch 180, manifest 192 and 512, maskable 512. *)

val map : ('a -> 'b) -> 'a set -> 'b set
val to_list : 'a set -> 'a list
val px : size -> int
val label : size -> string

val out : size -> string -> Lfm_native.Image.out
(** How the icon is drawn into the file at the path: fitted into its square; the apple-touch icon
    opaque on white, the maskable one padded to 70 % on white. *)

val identicon : string -> string
(** An SVG icon from a seed (the site's URL): a mirrored 5×5 grid, distinct per site. *)

val manifest : name:string -> icons:(string * int * bool) list -> string
(** The web manifest; icons as (URL, size, maskable). *)

val links :
  has:(string -> bool) ->
  authored_svg:bool ->
  ico:string ->
  svg:string option ->
  apple:string ->
  manifest:string ->
  Lfm_html.Html.node list
(** The icon links a page is missing; authored ones are never doubled. *)

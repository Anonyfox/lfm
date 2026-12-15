(** Stages 3 and 4 of a media run: what each resolved reference ships as, decided once on one
    domain, then the variants the cache lacks encoded in one native call. An image gets WebP
    variants (1x and 2x for a fixed width, steps up to its own width for a fluid one), a share image
    a 1200×630 card, an icon its whole set, anything else ships as it is. *)

(** How one reference ships. *)
type placed =
  | Variants of (Variant.t * string) list * Variant.t
      (** Candidates with their srcset descriptors, and the one [src] names. *)
  | Single of Variant.t
  | Copied of Media_state.source  (** Shipped as it is. *)
  | Broken  (** Reported; the reference stays as written. *)

type t

val fixed_widths : width:int -> source:int -> (int * string) list
(** An image shown [width] CSS px wide, from a source [source] px wide: its candidates' widths and
    srcset descriptors, 1x and, when clearly sharper, 2x. *)

val fluid_widths : source:int -> (int * string) list * int
(** A fluid image from a source [source] px wide: the candidates' widths (480 to 2400 px steps below
    the source's width, then that width, at most 2400) with their [w] descriptors, and the width
    [src] names (the candidate nearest 960 px). *)

val run : Media_state.t -> Media_resolve.t -> Media_state.page list -> t
(** Plans every reference and every page's icon set, then encodes. *)

val img : t -> Media_state.page -> string -> Lfm_html.Html.Attr.t -> placed option
(** An [<img>] of this page, by its source and sizing attributes. [None] if unplanned. *)

val other : t -> string -> Refs.kind -> placed option
(** Any other reference, by its source and kind: [None] if unplanned. *)

val icons : t -> string -> Variant.t Icons.set option
(** The icon set from this source, [None] if absent or unusable. *)

val used : t -> string list
(** The cache entries the variants of this run need, for {!Media.sweep}. *)

val encoded : t -> int
(** Variants encoded now; the rest came from the cache. *)

val seconds : t -> float
(** Time spent encoding. *)

type generation

val generation : t -> generation
(** The identity of this plan. Pages that still see it can skip replaying individual lookups. *)

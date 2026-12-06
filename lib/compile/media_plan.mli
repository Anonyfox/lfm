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

val run : Media_state.t -> Media_resolve.t -> Media_state.page list -> t
(** Plans every reference and every page's icon set, then encodes. *)

val img : t -> Media_state.page -> string -> Lfm_tmpl.Html.Attr.t -> placed option
(** An [<img>] of this page, by its source and attributes. *)

val other : t -> string -> Refs.kind -> placed option
(** Any other reference, by its source and kind: the same wherever it appears. *)

val icons : t -> string -> Variant.t Icons.set option
(** The icon set made from this source, when it could be made. *)

val used : t -> string list
(** The cache entries the variants of this run need, for {!Media.sweep}. *)

val encoded : t -> int
(** Variants encoded now; the rest came from the cache. *)

val seconds : t -> float
(** Time spent encoding. *)

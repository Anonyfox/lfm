(** What a painted page looks like, counted from its pixels (design.machine, section 13): the
    colours it spends, where its colour concentrates, smooth ramps and soft blobs, flat surfaces and
    empty stretches, and a perceptual hash of a region (design.cross-page). The painter makes the
    pixels ({!Lfm_native.Paint}, format [`Rgb]). *)

type t

val v : ?skip:(int * int * int * int) list -> width:int -> height:int -> string -> t
(** RGB rows, three bytes a pixel; [skip]: rectangles ([x], [y], width, height in pixels) left out
    of {!colour} and {!surface}: the page's media, so the design is judged, not its photos. *)

type colour = {
  saturated : float;  (** Share of pixels with saturation over 0.25 and value over 0.2. *)
  hue_entropy : float;  (** Bits, over 12 hue bins of the saturated pixels; 0 with none. *)
  violet_blue : float;  (** Share of the saturated pixels between 200° and 290° of hue. *)
  mean_saturation : float;
  ground : float;  (** The median lightness, 0 to 1. *)
  dark : float;  (** Share of pixels darker than 0.2. *)
  palette : int;  (** Colours (4 bits a channel) that cover 0.5 % of the page or more. *)
}

val colour : t -> colour

type surface = {
  flat : float;  (** Share of 8-pixel blocks of one colour. *)
  ramps : float;  (** Share of blocks that are smooth ramps between colours: gradients. *)
  blobs : float;  (** Share of blocks that are smooth, saturated ramps unlike the ground: orbs. *)
  empty_rows : float;  (** Share of rows of one colour edge to edge. *)
}

val surface : ?b:int -> t -> ground:float -> surface
(** [b]: the block size in pixels, 8 by default; [ground] the page's median lightness. *)

val phash : t -> x:int -> y:int -> w:int -> h:int -> int64
(** The region's perceptual hash: its 8×8 lowest DCT frequencies of a 32×32 grey copy, each above or
    below their median. *)

val distance : int64 -> int64 -> int
(** Bits that differ between two hashes. *)

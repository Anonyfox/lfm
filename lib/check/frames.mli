(** The page as a visitor scrolls it (6.5, tier 2): one screen size's frames, half a screen apart
    from the top to the bottom, as Go's Chrome probe took them, and where each element shows in a
    frame. Fixed boxes stay where the viewport puts them; sticky boxes stick at their [top] or
    [bottom] inside their parent, which Blitz does not do itself; everything else scrolls. Built
    from the style model's boxes and paint order, without a browser. *)

type t

type gap = {
  feature : string;  (** What lfm cannot lay out or paint yet, as findings name it. *)
  root : int;  (** The element that uses it; its whole subtree is affected. *)
  geometry : bool;  (** Boxes there are unreliable; otherwise only what is painted is. *)
}
(** An engine gap (6.5): an area lfm reports as unverified instead of judging it. *)

val make : Ctx.t -> Styles.variant -> t
(** The variant's frame model, built once per page; the page must have styles ({!Styles.available}).
*)

val viewport : t -> float * float
(** Width and height. *)

val height : t -> float
(** How tall the page lays out. *)

val scrolls : t -> float list
(** Where each frame starts: every half screen from 0, the last one showing the page's bottom. *)

type frame
(** The page scrolled to one position: where every sticky box has moved, computed once. *)

val frame : t -> scroll:float -> frame
val scroll : frame -> float

val rect : frame -> int -> float * float * float * float
(** The element's box in the viewport in this frame: x, y, width, height. *)

val shift : frame -> int -> float
(** What to add to a page y of something inside the element (a line of its text) to place it in the
    viewport. *)

val alpha : t -> int -> float
(** The element's opacity as it shows: its own times every ancestor's; 0 without a box. *)

val pinned : t -> int -> int
(** The pinned layer the element is part of: the nearest fixed or sticky box around it (itself
    included) at least a fifth of the screen tall; [-1] for none. *)

val chrome : t -> int -> bool
(** Inside a fixed box, or a sticky one under a fifth of the screen tall (a header bar): there in
    every frame, so it never makes one worth reading. *)

val paint : t -> int -> int
(** The element's place in paint order, its nearest painted box's for an inline element. *)

val visible : t -> int -> float * float * float * float -> (float * float * float * float) option
(** [visible t i r]: the part of [r] (a page rectangle of something inside element [i], such as a
    run of its text) that the boxes around [i] let show; boxes that clip their overflow cut it, a
    [clip-path: inset(50%)] (screen-reader text) hides it. [None] when nothing shows. *)

val unsupported : (string -> string) -> (string * bool) option
(** What lfm cannot lay out or paint yet in an element's own computed style ([get] by CSS name), and
    whether boxes there are unreliable: subgrid, a 3D perspective, multi-column layout, SVG filters.
*)

val unsupported_props : string list
(** The CSS properties {!unsupported} reads. *)

val gap : t -> int -> gap option
(** The gap the element is in, the outermost one around it: [subgrid] and a 3D perspective make
    boxes unreliable, [filter: url()] what is painted. *)

val inside : Dom.t -> int -> int -> bool
(** [inside d outer i]: [i] is [outer] or in its subtree. *)

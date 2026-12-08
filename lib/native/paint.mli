(** The page painted as a visitor scrolls it (6.5, tier 2): frames every half screen from the top to
    the bottom of the page (at most 40), each a JPEG, for review by eye; lfm dev serves them at
    /_dev/frames/. Fixed boxes stay in the viewport, sticky boxes stick. Nothing is written to disk
    (see native/rust/src/frames.rs). *)

type input = { html : string; base : string; width : int; height : int }

type frames = {
  height : float;  (** How tall the page lays out. *)
  shots : (float * string) list;  (** Each frame's scroll offset and its JPEG. *)
}

val frames :
  ?paths:string list ->
  files:Style.file list ->
  ('k * input) list ->
  (('k * (frames, string) Stdlib.result) list, string) Stdlib.result
(** Every page in one call, painted in parallel; [files] and [paths] as {!Style.compute} takes them.
    A page with scripts is painted as they leave each position. *)

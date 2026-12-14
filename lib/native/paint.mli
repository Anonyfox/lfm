(** The page painted as a visitor scrolls it (6.5, tier 2): frames every half screen from the top to
    the bottom of the page (at most 40), each a JPEG, for review by eye; lfm dev serves them at
    /_dev/frames/. Fixed boxes stay in the viewport, sticky boxes stick. Nothing is written to disk
    (see native/rust/src/frames.rs). *)

type input = { html : string; base : string; width : int; height : int }

type options = {
  frames : bool;  (** The scroll series. *)
  full : bool;
      (** The whole page in one image: laid out at the screen's height ([100vh] kept), painted over
          its whole height, fixed boxes once at the top, sticky boxes in place; as the scroll walk
          leaves it, or without scripts once finite animations ended. *)
  scale : float;  (** Device pixels per CSS pixel. *)
  dark : bool;
  reduced : bool;  (** Reduced motion asked for. *)
  scripts : bool;  (** Run the page's scripts. *)
  format : [ `Png | `Jpeg | `Webp | `Rgb ];
      (** The full page's; frames are JPEG. [`Rgb]: its pixels, three bytes each, row by row, for
          lfm's own measures. *)
  limit : int;
      (** The most bytes a JPEG or WebP full page may take, [0] for no limit: its quality falls from
          90 by 8 down to 50 until it fits (shops cap listing images); at 50 it is answered as it
          is, so the caller checks its size. *)
}

val default : options
(** Frames only, at 1×, light, scripts run: what lfm dev shows. *)

type full = {
  image : string;
  width : int;  (** In pixels. *)
  height : int;
  cut : bool;  (** The page is taller than the format holds (WebP 16,383 px, else 65,520). *)
}

type frames = {
  height : float;  (** How tall the page lays out. *)
  shots : (float * string) list;  (** Each frame's scroll offset and its JPEG. *)
  full : full option;  (** With [options.full]. *)
}

val frames :
  ?options:options ->
  ?paths:string list ->
  files:Style.file list ->
  ('k * input) list ->
  (('k * (frames, string) Stdlib.result) list, string) Stdlib.result
(** Every page in one call, painted in parallel; [files] and [paths] as {!Style.compute} takes them.
    A page with scripts is painted as they leave each position. *)

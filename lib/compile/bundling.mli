(** The bundling mode (6.2, config key ["assets"]) and what it inlines. *)

type mode =
  | Dynamic  (** Inline what keeps the page fast and fully crawlable, files for the rest. *)
  | Compact  (** One HTML file per page, however large. *)
  | Efficient  (** No inlining. *)

val of_config : Lfm_site.Config.t option -> mode

val inline_limit : int
(** About 24 KiB raw per inlined item in [Dynamic]. *)

val document_target : int
(** About 256 KiB: above it, [Dynamic] moves the largest inlined items out. *)

val inline : mode -> shared:bool -> bytes:int -> bool
(** Whether an item of this size, used by one page or several, goes inline. *)

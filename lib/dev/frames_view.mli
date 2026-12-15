type t
(** The site's pending drawings, one per page. *)

val start : share:Share.t -> sw:Eio.Switch.t -> compiling:bool ref -> notify:(string -> unit) -> t
(** Start the low-priority worker. Notify the page's frames view after the PNGs are installed. *)

val submit : t -> Preview.t -> Lfm_compile.Build.preview -> Lfm_compile.Build.frame list -> unit
(** Replace the paint inputs and queue pages whose output changed, including broken pages. *)

val resume : t -> unit
(** Resume the worker when compilation ends, even if discovery failed and supplied no pages. *)

val idle : t -> bool
(** Whether all requested frames have finished painting. *)

val view : t -> string -> Http.response
(** Serve the index, a page's view (drawing missing frames first) or a PNG. *)

val paint :
  files:Lfm_native.Style.file list ->
  paths:string list ->
  Lfm_compile.Build.frame ->
  (string * string) list
(** The newest page as PNG bytes by viewport name. Omit failed drawings. *)

type t
(** The site's pending drawings, one per page. *)

val start : sw:Eio.Switch.t -> compiling:bool ref -> notify:(string -> unit) -> t
(** Start the low-priority worker. Notify the page's frames view after the PNGs are installed. *)

val submit : t -> Preview.t -> Lfm_compile.Build.preview -> Lfm_compile.Build.frame list -> unit
(** Replace the paint inputs and queue pages whose output changed, including broken pages. *)

val view : t -> string -> Http.response
(** Serve the frame index, a page's view or one of its three PNGs. *)

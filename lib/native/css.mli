(** Lightning CSS (native/rust/src/css.rs). *)

type sheet = { path : string; code : string }
(** [path] is where the source lives: [@import]s resolve from its folder. *)

type url = { placeholder : string; url : string; file : string; line : int; column : int }
(** A [url()] in the output code, written as [placeholder]; [url] is relative to [file], the
    stylesheet that wrote it, which may be an import. *)

type result = {
  code : string;
  errors : Engine.problem list;
  warnings : Engine.problem list;
  inputs : string list;  (** Files the bundler read while resolving imports for this sheet. *)
  urls : url list;
}
(** [warnings]: invalid declarations CSS would drop silently. [urls]: every [url()], to be replaced
    by its final address. *)

val bundle :
  minify:bool -> root:string -> ('k * sheet) list -> (('k * result) list, string) Stdlib.result
(** Lightning CSS: [@import]s inlined, lowered for modern browsers, minified. Each sheet comes back
    with its own key, in order. An [@import] outside [root] (the site) is an error. *)

(** A printable, made and verified in memory (rewrite/printable.md 5): rendered and numbered
    ({!Build}), laid out as printed and checked ({!Layout}). What compile calls for each page that
    has one. *)

type t = {
  built : Build.t;
  laid : Layout.laid list;  (** Each edition laid out; empty when rendering found errors. *)
  findings : Lfm_base.Diagnostic.t list;  (** Every finding: the build's, then the layout's. *)
}

val make : ?par:Lfm_par.t -> Build.input -> t

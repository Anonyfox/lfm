(** A printable, made and verified in memory (rewrite/printable.md 5): rendered and numbered
    ({!Build}), laid out as printed and checked ({!Layout}), printed and proven
    ({!Lfm_native.Print}). What compile calls for each page that has one. *)

type pdf = {
  edition : Edition.t;
  file : string;  (** [<slug>-<edition>.pdf] *)
  bytes : string;
  pages : int;
  previews : string list;  (** Each page as a JPEG at 1×, for lfm dev and listing images. *)
}

type t = {
  built : Build.t;
  laid : Layout.laid list;  (** Each edition laid out; empty when rendering found errors. *)
  pdfs : pdf list;  (** Each edition printed and proven; none while any finding is an error. *)
  findings : Lfm_base.Diagnostic.t list;
      (** Every finding: the build's, the layout's, then the proof's. *)
}

val slug : string -> string
(** The printable's name as the start of its file names: [Kitchen Binder: 2027] →
    [kitchen-binder-2027]. *)

val make : ?par:Lfm_par.t -> Build.input -> t

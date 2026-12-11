(** Characters a font lacks, judged once for every medium: what a page and a printable report when
    the family an element names first has no glyph for some of its characters. *)

val rule : Lfm_base.Rule.t
(** [layout.glyphs]: another font draws them, letters of another shape in the middle of a word. *)

type group = {
  first : string;  (** The family named first. *)
  drawn : string;  (** The family that draws instead; [""] for none of the document's own. *)
  els : int list;  (** The elements, in document order. *)
  chars : string;  (** The characters, each once. *)
}

val groups : Dom.t -> Lfm_native.Style.glyph list -> group list
(** The layout's records by family and replacement, in order; elements whose author documented a
    reason ([data-reason]) are left out. *)

val says : group -> string
(** ["Fraunces has no glyph for → ✓, so Inter draws them"]. *)

val fix : string

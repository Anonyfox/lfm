(** The design family's shared ground (section 13): its rules, the signals one analysis per page
    collects, and the helpers every signal reads the page with. A strong signal is an error of its
    own rule; a weak one only counts towards [design.defaults]. *)

(** {1 Rules} *)

val palette : Lfm_base.Rule.t
val gradient_text : Lfm_base.Rule.t
val glow : Lfm_base.Rule.t
val eyebrows : Lfm_base.Rule.t
val type_ : Lfm_base.Rule.t
val emoji : Lfm_base.Rule.t
val hero : Lfm_base.Rule.t
val cards : Lfm_base.Rule.t
val stats : Lfm_base.Rule.t
val stripes : Lfm_base.Rule.t
val glass : Lfm_base.Rule.t
val surfaces : Lfm_base.Rule.t
val motion : Lfm_base.Rule.t
val arrows : Lfm_base.Rule.t
val chrome : Lfm_base.Rule.t
val mono : Lfm_base.Rule.t
val proof : Lfm_base.Rule.t
val sections : Lfm_base.Rule.t
val kit : Lfm_base.Rule.t
val defaults : Lfm_base.Rule.t

val rules : Lfm_base.Rule.t list
(** Every rule above: what the design check runs. *)

(** {1 The analysis} *)

type signal = {
  rule : Lfm_base.Rule.t;
  kind : string;  (** What design.defaults lists. *)
  strong : bool;
  el : int option;
  message : string;
  fix : string;
}

type a = {
  c : Ctx.t;
  d : Dom.t;
  n : int;
  shown : bool array;  (** Rendered in some variant, not template content, not closed. *)
  variants : Styles.variant list;
      (** The variants with styles of their own: one whose every element has the row of an earlier
          one says nothing new. The phone first. *)
  texts : string option array;
  kid_lists : int list option array;
  class_lists : string list option array;
  mutable signals : signal list;  (** Newest first. *)
  justified : (string, unit) Hashtbl.t;  (** Kinds an exempt element would have shown. *)
  seen : (string, unit) Hashtbl.t;
  colors : (string, Lfm_palette.Color.t list) Hashtbl.t;
}
(** One page's analysis: the page, caches the signals share, and the signals found so far. *)

val icon_cards : string
(** Kinds another check reads back (the stock sections a page has): named once, so the two cannot
    drift apart. *)

val proof_furniture : string
val stat_strip : string

val once : a -> string -> bool
(** True the first time [key] is asked for on the page. *)

val add :
  a ->
  ?el:int ->
  ?strong:bool ->
  ?message:string ->
  ?fix:string ->
  Lfm_base.Rule.t ->
  string ->
  unit
(** A signal of [kind]; under data-reason the kind is justified instead. *)

val exempted : a -> string -> int -> bool
(** An element a count leaves out because its author gave a reason: the kind is justified. *)

(** {1 Reading the page} *)

val text : a -> int -> string
(** The element's text, white space squashed, once per element. *)

val colors : a -> string -> Lfm_palette.Color.t list
(** The colours in a computed value, parsed once per value. *)

val words : string -> int
val get : a -> Styles.variant -> int -> Styles.prop -> string
val phone : Styles.variant
val range : int -> int list

val heading : a -> int -> bool
(** An HTML [h1] to [h6]. *)

val classes : a -> int -> string list
(** Its classes, lowercased. *)

val kids : a -> int -> int list
(** Element children, scripts and templates aside. *)

val prev_sibling : a -> int -> int

val inside : a -> int -> string list -> bool
(** The element or an ancestor is an HTML element with one of these names. *)

val quote : a -> int -> string
(** How a finding quotes an element's text: at most 40 characters. *)

val scheme : Styles.variant -> string
(** [" in the dark scheme"] for a dark variant, else [""]. *)

val codepoints : string -> int list
(** Code points, for emoji and arrows; invalid bytes pass as themselves. *)

val starts_word : string -> int -> bool
val ends_word : string -> int -> bool

val has_words : string -> string -> bool
(** [lit] in [s] as whole words. *)

val lower : string -> string

val by_row : a -> (int, bool) Hashtbl.t -> Styles.variant -> int -> (unit -> bool) -> bool
(** [f] for the element's style in [v], judged once per distinct style: [f] reads its values only.
*)

val most :
  a ->
  string ->
  ?also:(Styles.variant -> int -> bool) ->
  ?extra:(Styles.variant -> int -> bool) ->
  (Styles.variant -> int -> bool) ->
  Styles.variant * int list
(** Elements showing a pattern in the variant with the most of them, in document order: [pred] reads
    the element's values only (judged once per distinct style), [also] anything else, [extra] a hit
    [pred] cannot see from the element's own row (its pseudo-elements). *)

val round : a -> Styles.variant -> int -> bool
(** Rounded to a pill or a circle. *)

val pseudos : a -> Styles.variant -> int -> Styles.pseudo list
(** Its ::before and ::after, where they have a box: decoration drawn without markup. *)

val pseudo_round : a -> Styles.variant -> int -> Styles.pseudo -> bool

val shape : a -> int -> string
(** Its tag, sorted classes and child tags, for finding repeated siblings. *)

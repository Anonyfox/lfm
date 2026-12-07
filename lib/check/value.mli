(** Reading the resolved values the style model answers: lengths, lists and shadows, in the forms
    Stylo serialises them ([12px], [50%], [rgba(0, 0, 0, 0.1) 0px 4px 6px -1px]). *)

val px : string -> float option
(** [12px], [0]; [None] for anything else ([auto], [50%], [normal]). *)

val px0 : string -> float
(** {!px} of the first word, [0.] when it is not a length. *)

val percent : string -> float option
(** [50%]. *)

val split : string -> string list
(** A list split at its top-level commas, each part trimmed: commas inside functions stay. *)

type shadow = { lengths : float list; colors : Color.t list; inset : bool }
(** One layer of [box-shadow] or [text-shadow]: offsets, blur and spread in order. *)

val shadows : string -> shadow list
(** [[]] for [none]. *)

val blur : string -> float option
(** The radius of a [blur()] in a [filter] or [backdrop-filter] value, in pixels. *)

val none : string -> bool
(** [""], [none], [normal], [auto] or [0px]: nothing set. *)

val clear : string -> bool
(** A colour value that paints nothing: transparent or alpha 0, or not a colour. *)

val percent_decode : string -> string
(** [%xx] escapes decoded; a malformed escape stays as written. *)

val data_payload : string -> string option
(** What a [data:] URL holds, Base64 or percent-encoded; [None] when unreadable. *)

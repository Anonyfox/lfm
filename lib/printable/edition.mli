(** A printable's editions (rewrite/printable.md 3, 4): every paper times every variant value, from
    [deliverables.printable]. Each is what the template sees as [edition] and the classes on
    [<html>], so most variants are plain CSS. *)

type paper = { key : string; label : string; width : float; height : float; digital : bool }
(** Width and height in mm, portrait. *)

val papers : paper list
(** [a4], [letter], [a5], [half-letter], [tablet]: {!Lfm_site.Schema.papers}, in that order. *)

type t = {
  key : string;  (** [a4-color]: the paper, then each axis's value; the PDF's file name ends so. *)
  label : string;  (** [A4 · color] *)
  paper : paper;
  axes : (string * string) list;  (** Each variant axis and its value, in config order. *)
}

val of_config :
  lang:string -> Lfm_site.Config.t option -> (t list, Lfm_base.Diagnostic.t list) result
(** The editions of [deliverables.printable] (its value), papers outermost. Without [papers]: letter
    for [en-US] and [en-CA], A4 elsewhere. Findings point at the key. *)

val value : t -> Lfm_tmpl.Value.t
(** [edition]: [key], [label], [paper] ([key], [label], [width], [height], [digital]) and each axis
    by name. *)

val classes : t -> string list
(** The paper key and every axis value: the classes of the edition's [<html>]. *)

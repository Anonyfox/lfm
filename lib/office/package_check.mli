(** An Office package re-read as Word or PowerPoint reads it (rewrite/document.md 7.1, deck.md 7):
    what every OOXML file lfm writes must hold, whatever its format. Each format adds its own checks
    through [more].

    - every XML part against ECMA-376 transitional and Microsoft's extensions ({!Lfm_native.Xsd});
    - a content type for every part, and no override naming a part the package lacks;
    - relationship ids unique, every internal target present, every [r:] attribute of a part (ids,
      embeds, links) naming one of its relationships, and every part reached ({!structure});
    - ZIP entries of version 2.0 or later, dated, with no data descriptor. *)

type package = {
  entries : Lfm_base.Zip.header list;  (** In archive order. *)
  names : (string, Lfm_base.Zip.header) Hashtbl.t;  (** By part name. *)
  parts : (string * string) list;  (** Every [.xml] and [.rels] part that could be read. *)
  rels : (string, (string, string * bool) Hashtbl.t) Hashtbl.t;
      (** By source part ([""] the package): relationship id to (resolved target, external). *)
}

val part : package -> string -> string option
(** An XML part's text by name. *)

val relationship : package -> source:string -> string -> (string * bool) option
(** A source part's relationship by id: its resolved target and whether it is external. *)

val target : source:string -> string -> string
(** A relationship's target as a part name, resolved against its source part ([""] the package). *)

val rels_part : string -> string
(** The relationships part of a part: [word/_rels/document.xml.rels], [_rels/.rels] for [""]. *)

val head : Lfm_base.Zip.header -> int -> string option
(** The first [n] bytes of an entry (fewer when it is shorter), inflated as needed. *)

val tags : string -> (string * (string * string) list) list
(** Every start and empty-element tag of a part, in order: its qualified name and attributes, values
    unescaped. A forgiving scan for parts already held to the schemas. *)

val local : string -> string
(** A qualified name's local part. *)

val structure :
  names:string list ->
  (string * string) list ->
  string list * (string, (string, string * bool) Hashtbl.t) Hashtbl.t
(** [structure ~names parts]: what every package's parts must hold together, as sentences naming the
    part: a content type for every part in [names] and none for a part it lacks; relationships with
    ids, unique, from a part that exists to parts that exist; every [r:] attribute of a part naming
    one of its relationships; every part reached from the package's relationships (no orphan). And
    the relationships read, by source part. [parts]: the XML and relationship parts by name. *)

val check :
  format:Lfm_native.Xsd.format ->
  app:string ->
  rule:Lfm_base.Rule.t ->
  fix:string ->
  ?more:(package -> (string -> unit) -> unit) ->
  file:string ->
  string ->
  Lfm_base.Diagnostic.t list
(** [check ~format ~app ~rule ~fix ~file bytes]: the findings of one package of [rule], each with
    [fix], [file] as they name it and [app] as the program that opens it; then [more] with the read
    package and the function that adds a finding. Empty when [app] opens it without repair. *)

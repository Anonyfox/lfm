(** Schema.org's JSON-LD context (release 30.1), as expansion reads it. *)

val vocab : string
(** [http://schema.org/]: the HTTP vocabulary, even for the HTTPS context. *)

val aliases : (string * string) list
(** [id] and [type]: keyword aliases. *)

val terms : (string * string) list
(** Terms whose IRI is not the vocabulary's own, as compact IRIs ([HTML] is [rdf:HTML]). *)

val prefixes : (string * string) list
(** Compact-IRI prefixes ([schema], [foaf], [dct], …). *)

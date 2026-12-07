(** JSON-LD 1.1 expansion, offline, for the subset structured data uses: the bundled Schema.org
    context, inline contexts of [@vocab], [@base], [@language], prefixes and simple term definitions
    ([@id], [@type] coercion, [@set] and [@list] containers), [@graph], node and value objects,
    lists and sets. Features beyond that are reported as not verified, never guessed at. *)

type finding =
  | Structure of string  (** Invalid JSON-LD: processors reject the block. *)
  | Context of string  (** Not verified: a remote context, or a feature outside the subset. *)
  | Dropped of string  (** Properties processors discard, or a block with no node data. *)

val run : base:string option -> Lfm_base.Json.t -> Lfm_base.Json.t list * finding list
(** The block's node objects, expanded ([@graph]s flattened one level, bare references and free
    values left out), and what is wrong with it. [base] resolves relative [@id]s. *)

(** {1 Reading expanded nodes} *)

val values : Lfm_base.Json.t -> string -> Lfm_base.Json.t list
(** A Schema.org property's values ([name]), under the HTTP or HTTPS vocabulary. *)

val types : Lfm_base.Json.t -> string list

val has_type : Lfm_base.Json.t -> string list -> bool
(** One of these Schema.org types ([Organization]). *)

val id : Lfm_base.Json.t -> string option

val text : Lfm_base.Json.t -> string option
(** A value's text, or a reference's IRI. *)

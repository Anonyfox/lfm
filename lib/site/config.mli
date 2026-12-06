(** A page's effective config: [lfm-root.json] merged with its [lfm.json] (section 2). Objects merge
    key by key, every other value replaces, [null] removes. The merge never fails; every value keeps
    the file and span that supplied it, so findings point at the right file. *)

type source = Root | Page  (** [lfm-root.json], or a page's own [lfm.json]. *)
type origin = { file : string; span : Lfm_base.Json_src.span; source : source }

type t = { value : value; origin : origin }

and value =
  | Null
  | Bool of bool
  | Int of int
  | Float of float
  | String of string
  | Array of t list
  | Object of (string * member) list
      (** Root keys in root order, then new page keys in page order. *)

and member = { key_origin : origin; v : t }

val location : origin -> Lfm_base.Diagnostic.location
(** Where a value or key was written, for findings. *)

val of_source : source:source -> file:string -> Lfm_base.Json_src.t -> t

val merge : root:t -> page:t -> t
(** The three rules. *)

val get : t -> string list -> t option
(** The value at a key path. *)

val parse : file:string -> string -> (t, Lfm_base.Diagnostic.t list) result
(** A config file's text: one JSON object, every value with its origin; the site's root config when
    the file is lfm-root.json. *)

val find : t -> string -> t option
(** The value at a dotted key, such as [rules.design.mono]: keys may hold dots themselves. *)

val flatten : t -> (string * t) list
(** Every leaf with its dotted key path, in config order: what [lfm config] prints. *)

val to_json : t -> Lfm_base.Json.t

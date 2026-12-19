(** lfm's own config keys, as data (5.2): their types, where they may be set, and how they may
    change from the root to a page (section 2). Every other key is the author's, readable by
    templates; one that nothing reads is reported. *)

(** The keys lfm itself reads by name, spelled once. *)
module Key : sig
  val url : string
  val trailing_slash : string
  val assets : string
  val pages : string
  val updated : string
  val translation_key : string
  val link_params : string
  val mounts : string
  val feed : string
end

type key = {
  name : string;
  doc : string;
  default : Lfm_base.Json.t option;  (** What lfm uses while the config leaves the key out. *)
}

val papers : string list
(** The paper sizes a printable is made in: [deliverables.printable.papers] takes these. *)

val keys : key list
(** lfm's keys with their documentation, for [lfm config <page> <key>] and the reference. *)

val doc : string -> string option
(** What a dotted key means: its own line when it has one (a kind's [sell], [path], [offer], the
    bundle's keys), else its top-level key's; [None] for a key lfm does not know. *)

val nested : (string * string) list
(** Nested keys with a line of their own ([deliverables.*.sell], the bundle's keys), as dotted
    patterns where [*] is any one segment, with that line. *)

val describe : string -> (string * (string * string) list) option
(** A dotted key the schema knows, set or not: its top key's documentation and what it takes, as
    [(field, shape)] for an object, or one [("", shape)] for a value. [None] for a key lfm does not
    know. *)

val site_wide : string list
(** Keys that hold for the whole site: in a site, only [lfm-root.json] sets them. *)

val page_only : string list
(** Keys that describe one page ([updated], [translationKey]): in a site, only a page's own
    [lfm.json] sets them. *)

val derived : string list
(** The page fields lfm derives from the folders ([path], [parent], …): no config may set them. *)

val validate : ?metadata:bool -> site:bool -> Config.t -> Lfm_base.Diagnostic.t list
(** Types and required keys of an effective config, each finding at the value's origin. *)

val tighten : root:Config.t -> own:Config.t -> page:Config.t -> Lfm_base.Diagnostic.t list
(** Limits only tighten: budgets go lower, rule levels and intensity go up, and no [null] in the
    page's [own] lfm.json removes one. [page] is its effective config. *)

val retired_keys : string list
(** The top-level keys only Go lfm read: [schemaVersion], [data], [urls], [links], [footer],
    [build]. lfm reads none of them. *)

val retired : Config.t -> Lfm_base.Diagnostic.t list
(** Each Go lfm key of a config ([config.retired]), at its key, saying where its value went. *)

val unused : read:(string -> bool) -> Config.t -> Lfm_base.Diagnostic.t list
(** The top-level keys of one config file that neither lfm nor any template reads ([read name]). *)

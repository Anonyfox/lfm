(** lfm's own config keys, as data (5.2): their types, where they may be set, and how they may
    change from the root to a page (section 2). Every other key is the author's, readable by
    templates; one that nothing reads is reported. *)

type key = { name : string; doc : string }

val keys : key list
(** lfm's keys with their documentation, for [lfm config <page> <key>] and the reference. *)

val validate : site:bool -> Config.t -> Lfm_base.Diagnostic.t list
(** Types and required keys of an effective config, each finding at the value's origin. *)

val tighten : root:Config.t -> own:Config.t -> page:Config.t -> Lfm_base.Diagnostic.t list
(** Limits only tighten: budgets go lower, rule levels and intensity go up, and no [null] in the
    page's [own] lfm.json removes one. [page] is its effective config. *)

val unused : read:(string -> bool) -> Config.t -> Lfm_base.Diagnostic.t list
(** The top-level keys of one config file that neither lfm nor any template reads ([read name]). *)

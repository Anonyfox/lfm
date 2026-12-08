(** What a page's effective config sets for the checks, read once per compile: its rule levels,
    budgets, offers, copy policy and intensity. The compile, the brief and lfm check of the same
    page as deployed all take it from here. *)

type t = {
  level : Lfm_base.Rule_id.t -> Lfm_check.Page.level option;
  budget : string -> int option;
  offers : Lfm_check.Page.offer list;
  copy : Lfm_check.Page.copy;
  intensity : Lfm_base.Intensity.t;  (** [Restrained] unless the config raises it. *)
  text : string;
      (** The effective config as one JSON text: what a page's checks are computed from, for the
          verify memo's key. *)
}

val none : t
(** No config: defaults everywhere (lfm check of a page without its source). *)

val of_config : Lfm_site.Config.t -> t * Lfm_base.Diagnostic.t list
(** The settings, and the offers' and copy config's findings. *)

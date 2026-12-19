(** [lfm check --rules]: the findings a check reports, by rule family ([seo]) or rule ID
    ([seo.title]), comma-separated; a leading [-] leaves a family or rule out. [check.*] findings
    (the target could not be read) are always reported. *)

type t

val parse : string -> (t, Lfm_base.Diagnostic.t list) result
(** A usage finding for a name that is no family or rule ID, with the closest one. *)

val apply : t -> Lfm_base.Diagnostic.t list -> Lfm_base.Diagnostic.t list * (string * string) list
(** The findings kept, and each family with findings left out, as the report's skipped entries. *)

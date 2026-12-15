(** The rule catalogue (section 8): every finding lfm reports names a rule defined here once, with
    its default severity and a one-line summary. Rules are defined at module initialisation, before
    any work starts, so the catalogue is complete and read-only while pages compile in parallel. *)

type t

val define : string -> ?severity:Severity.t -> ?fixed:bool -> ?help:string -> string -> t
(** [define id summary]: a rule, [Error] by default. [help] is what [lfm rules <id>] explains: what
    triggers the rule, why it matters to visitors, and how to fix it. Raises [Invalid_argument] on a
    malformed or duplicate ID, so a mistake fails at start-up and in every test run. A [fixed] rule
    holds every page to lfm's process (research and concept): config cannot change its level, so the
    only way past its findings is to resolve them. *)

val id : t -> Rule_id.t
val summary : t -> string
val severity : t -> Severity.t
val help : t -> string option
val fixed : t -> bool

val find : Rule_id.t -> t option
(** The rule with this ID, if lfm has one. *)

val rename : string -> t -> unit
(** [rename old rule]: lfm's rule [old] is now [rule], so config that still names it is told the new
    name. Called while modules initialise, next to the rule; [old] must no longer be a rule. *)

type resolution = Active of t | Renamed of t | Retired | Unknown

val resolve : Rule_id.t -> resolution
(** How to read an ID in config. Only a rename transfers a level. Retired IDs have no direct
    successor and must never be treated as spelling mistakes. *)

val catalogue : unit -> t list
(** Every defined rule, by ID. *)

val report : t -> ?at:Diagnostic.location -> string -> fix:string -> Diagnostic.t
(** A finding of this rule at its severity: the message (what is wrong) and the fix. A report site
    never chooses another severity; a warning and an error for one concern are two rules. *)

val at : t -> ?line:int -> ?column:int -> string -> string -> fix:string -> Diagnostic.t
(** [at rule file message ~fix]: a finding in a file, at [line] when given. *)

val at_level : Severity.t -> t -> ?at:Diagnostic.location -> string -> fix:string -> Diagnostic.t
(** A finding at the level a page's [rules] config sets for this rule: only the config's levels call
    it. *)

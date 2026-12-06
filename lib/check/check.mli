(** A check: the rules it reports and how it reads the page. Most checks visit elements by tag
    during the one walk the engine makes; a check about the whole page reads facts instead. A family
    of rules is one module with a static list of checks. *)

type visitor = {
  visit : int -> unit;  (** Each element the check asked for, in document order. *)
  finish : unit -> unit;  (** After the walk: report what needs the whole page. *)
}

type on =
  | Page  (** No element visits: [finish] only. *)
  | Every  (** Every element. *)
  | Tags of Tag.t list  (** Elements with these tags. *)

type t = private {
  name : string;
  rules : Lfm_base.Rule.t list;
  on : on;
  start : Ctx.t -> visitor;
  explains : (Lfm_base.Diagnostic.t -> bool) option;
      (** Other findings on the page that this check's finding is the cause of: one root cause, one
          finding. The engine folds those that are warnings into its fix; errors stay. *)
}

val elements : string -> Lfm_base.Rule.t list -> ?tags:string list -> (Ctx.t -> visitor) -> t
(** [elements name rules ~tags start]: [start] makes the page's visitor, holding what it gathers
    across elements; without [tags], every element. Tags are names of HTML elements, checked at
    start-up. *)

val each : string -> Lfm_base.Rule.t list -> ?tags:string list -> (Ctx.t -> int -> unit) -> t
(** A check that looks at each element alone. *)

val page :
  ?explains:(Lfm_base.Diagnostic.t -> bool) ->
  string ->
  Lfm_base.Rule.t list ->
  (Ctx.t -> unit) ->
  t
(** A check of the whole page. *)

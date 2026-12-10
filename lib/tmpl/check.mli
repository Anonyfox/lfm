(** The static checks before rendering (5.2, 5.3): every branch is checked, taken or not, against
    the shapes of the real values. All problems are reported, not only the first. *)

type shape = Shape.t

val shape_of : Value.t -> shape

val infer :
  name:string ->
  file:string ->
  Structure.node list ->
  (Component.t, Lfm_base.Diagnostic.t list) result
(** A component's inputs: the names it reads and does not bind, minus [site], [loop] and [caller].
    Reading [page] is an error: a component sees only its inputs and [site]. *)

val page :
  ?functions:Func.t list ->
  ?globals:(string * Value.t) list ->
  file:string ->
  page:Value.t ->
  site:shape ->
  components:Component.t list ->
  Structure.node list ->
  Lfm_base.Diagnostic.t list
(** Checks a page template and every component call in it. [site] is the site's shape, computed once
    per compile with {!shape_of}. [functions] and [globals]: a printable's (6.6), such as [edition]
    and [data]. *)

val component_name : string -> (unit, string * string) result
(** A component folder name: [a-z][a-z0-9_]*, not a reserved name. [Error (what, fix)]. *)

val calls : Structure.node list -> string list
(** Every component a template calls, in any branch, taken or not. *)

val fields : Structure.node list -> string list
(** Every field name a template reads, by any path: what makes a config key used. *)

val fields_raw : Structure.part list -> string list
(** The same for a [.js] or [.css] template. *)

val raw :
  file:string ->
  vars:(string * shape) list ->
  lang:Lit.lang ->
  Structure.part list ->
  Lfm_base.Diagnostic.t list
(** Checks a [.js] (with [js]) or [.css] template: [vars] are [page] and [site] for a page, [site]
    for a component. Such files call no components. *)

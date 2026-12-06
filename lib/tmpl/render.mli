(** Renders a template to HTML. Printing escapes for HTML; only [Markup] (component output, a call
    block's body) prints as it is. A problem at render time is a finding at its location: a missing
    value is [template.bindings], a value that cannot print is [template.value], a wrong type for an
    operation or filter is [template.render]. The static checker (section 5.2) moves these before
    rendering; the renderer stays total either way. *)

type component = { nodes : Structure.node list; uses_caller : bool; file : string }

type env = {
  globals : (string * Value.t) list;  (** [page] and [site] for a page; [site] for a component. *)
  components : (string * component) list;
  site : Value.t;
  record : string -> unit;
      (** Called with each component's name as it renders (5.3, what ships). *)
  origin : string;  (** The component being rendered; [""] in the page. *)
  depth : int;  (** How many components deep: [0] for a page. *)
}

val make_env :
  ?components:(string * component) list ->
  ?record:(string -> unit) ->
  globals:(string * Value.t) list ->
  site:Value.t ->
  unit ->
  env
(** An environment for a page or a template file: no components and no recording by default. *)

val render :
  env -> file:string -> Structure.node list -> (Html.node list, Lfm_base.Diagnostic.t) result

val raw :
  env -> file:string -> js:bool -> Structure.part list -> (string, Lfm_base.Diagnostic.t) result
(** A [.js] or [.css] template: values printed as JSON literals in JS, as checked plain values in
    CSS. *)

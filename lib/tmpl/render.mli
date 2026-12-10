(** Renders a template to HTML. Printing escapes for HTML; only [Markup] (component output, a call
    block's body) prints as it is. A problem at render time is a finding at its location: a missing
    value is [template.bindings], a value that cannot print is [template.value], a wrong type for an
    operation or filter is [template.render]. The static checker (section 5.2) moves these before
    rendering; the renderer stays total either way. *)

type env = {
  globals : (string * Value.t) list;  (** [page] and [site] for a page; [site] for a component. *)
  components : Component.t list;
  site : Value.t;
  record : string -> unit;
      (** Called with each component's name as it renders (5.3, what ships). *)
  warn : Lfm_base.Diagnostic.t -> unit;
      (** Called with each warning a render finds: [template.empty]. A component rendered many times
          warns as often; the caller keeps each once. *)
  origin : string;  (** The component being rendered; [""] in the page. *)
  file : string;
      (** The template being rendered, set by {!render} and by each component call: every element
          carries it with its line ({!Html.at}). *)
  depth : int;  (** How many components deep: [0] for a page. *)
  functions : Func.t list;  (** A printable's functions (6.6); none for a page. *)
  limit : int -> (string * string) option;
      (** Asked with the bytes each node adds, and with [0] once per loop round: [Some (what, fix)]
          stops the render with a [template.render] finding there. A printable's output and time
          limits (6.6); pages need none. *)
}

val make_env :
  ?components:Component.t list ->
  ?functions:Func.t list ->
  ?limit:(int -> (string * string) option) ->
  ?record:(string -> unit) ->
  ?warn:(Lfm_base.Diagnostic.t -> unit) ->
  globals:(string * Value.t) list ->
  site:Value.t ->
  unit ->
  env
(** An environment for a page or a template file: no components and no recording by default. *)

val render :
  env -> file:string -> Structure.node list -> (Html.node list, Lfm_base.Diagnostic.t) result

val json :
  env -> file:string -> Structure.part list -> (Lfm_base.Json.t, Lfm_base.Diagnostic.t) result
(** A config string that is a template ([jsonld], 5.7): a string that is exactly one value becomes
    that value with its JSON type; anything else becomes the text with the values spliced in. *)

val raw :
  env ->
  file:string ->
  lang:Lit.lang ->
  Structure.part list ->
  (string, Lfm_base.Diagnostic.t) result
(** A [.js] or [.css] template: values printed as JSON literals in JS, as checked plain values in
    CSS. *)

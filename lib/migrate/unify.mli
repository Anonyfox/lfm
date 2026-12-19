(** Copies of one partial that differ between pages, made one component: links resolved against each
    copy's page, [aria-current] on the link to the calling page as a [current] input, and any other
    attribute value or text that differs as an input of its own, at most four. Copies whose element
    structure differs stay apart. *)

val resolve_path : base:string -> string -> string option
(** A relative address from a page at [base] (a path ending in [/]) as a path from the root; [None]
    for an absolute path, a URL with a scheme, a fragment or template syntax. *)

val links : resolve:(string -> string option) -> string -> string
(** Each link's [href] that [resolve] gives a new address, rewritten; the rest as written. *)

type result = {
  template : string;
  args : (string * (string * string) list) list;
      (** Per page, the arguments its calls gain: (input, expression). *)
}

val unify : (string * string * string * (string * string) list) list -> result option
(** [(page, its served path, its copy, the arguments its call passes)] as one template, or [None]. A
    link is the input or path its [href] prints; [aria-current] on it, or another element marked
    current in its place, must sit exactly on the page it leads to. *)

val call_args : string -> string -> (string * string) list
(** The arguments the first call of the component in a template passes: (input, expression). *)

val add_args : string -> (string * string) list -> string -> string
(** Every call of the component in a template gains the arguments. *)

val calls : string -> string -> bool
(** [calls name html]: the template calls the component. *)

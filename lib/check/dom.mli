(** A page's elements flattened in one walk, in document order (pre-order): element [i]'s subtree is
    the range [i .. last i], so descendants, children and ancestors are array steps, never searches.
    Origin marks are seen through; text stays in the tree, reached through {!children}.

    Names are as the browser reads them: HTML names lowercase, SVG and MathML ones as written (the
    parser corrects their case). An element's namespace follows the parser's rules: [svg] and [math]
    start foreign content, their HTML integration points ([foreignObject], [desc] and [title] in
    SVG; [mi], [mo], [mn], [ms], [mtext] and an HTML [annotation-xml] in MathML) hold HTML again.
    Only HTML elements have their own {!Tag}; foreign ones are {!Tag.other}. *)

type t

val build : ?at:(int -> Lfm_html.Html.at) -> Lfm_html.Html.node list -> t
(** [at i]: where element [i] was written, in place of the tree's own [at] (a page lfm built is
    checked on the browser's tree, with each element's position in the author's template). *)

val length : t -> int
val name : t -> int -> string
val tag : t -> int -> Tag.t
val is : t -> int -> Tag.t -> bool

val attrs : t -> int -> Lfm_html.Html.Attr.t
(** As written, escaped; an HTML element's names lowercase, as the parser reads them. *)

val attr : t -> int -> string -> string option
(** The value as plain text; [None] when absent or boolean. *)

val has : t -> int -> string -> bool
(** The attribute is present, with or without a value. *)

val children : t -> int -> Lfm_html.Html.node list
(** The element's child nodes, text included, origin marks as they are. *)

val text : t -> int -> string
(** The plain text inside the element (raw-text bodies aside). *)

val raw : t -> int -> string
(** A raw-text element's body ([script], [style]) as written. *)

val parent : t -> int -> int
(** [-1] for a top-level element. *)

val last : t -> int -> int
(** The last element of [i]'s subtree: [i] itself when it has no element inside. *)

val depth : t -> int -> int
(** [0] at the top. *)

val first_child : t -> int -> int
(** The first element inside [i], or [-1]. *)

val next_sibling : t -> int -> int
(** The next element with the same parent, or [-1]. *)

val foreign : t -> int -> bool
(** An SVG or MathML element. *)

val in_template : t -> int -> bool
(** Inside a [<template>]: inert content, not part of the page until a script uses it. *)

val hidden : t -> int -> bool
(** The element or an ancestor has the [hidden] attribute. *)

val aria_hidden : t -> int -> bool
(** The element or an ancestor has [aria-hidden="true"]: removed from the accessibility tree. *)

val closed : t -> int -> bool
(** Inside a closed [<dialog>] or [<details>] (outside the details' summary): not shown as the page
    loads. *)

val reasoned : t -> int -> bool
(** The element or an ancestor carries [data-reason="…"] with text: a decision the author
    documented, exempt from the design and copy rules (section 13). *)

val inactive : t -> int -> bool
(** Never focused or used as the page loads: in a template, [hidden] or [inert] (or inside one), or
    inside a closed [<dialog>] or [<details>] (outside the details' summary). *)

val at : t -> int -> Lfm_html.Html.at

val label : t -> int -> string
(** How a finding names the element: [<a#buy>], [<div.card>], [<p>]. *)

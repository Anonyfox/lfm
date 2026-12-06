(** The nearest open ancestor of one kind, as the walk goes down the page in document order: a check
    pushes the elements of its kind, and asks for the nearest one around the element it is at. Each
    element is pushed and dropped once, so asking is constant time however deep the page, where
    walking up from every element would be quadratic. *)

type t

val create : Dom.t -> t

val push : t -> int -> unit
(** Opens element [i]; ask {!nearest} for [i] itself before pushing it. *)

val nearest : t -> int -> int
(** The nearest pushed element whose subtree holds [i] (other than [i]), or [-1]. Elements must be
    asked about in document order. *)

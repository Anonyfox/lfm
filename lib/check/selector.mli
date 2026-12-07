(** CSS selectors for config entries that scope copy rules ([copyBans], [copyRequires]): a group of
    selectors of type ([p], [*]), [#id], [.class] and attribute tests ([[data-x]], [=], [~=], [|=],
    [^=], [$=], [*=]), joined by descendant and [>] combinators. Other selectors are refused by
    name, so a scope never silently matches nothing. *)

type t

val parse : string -> (t, string) result
val matches : Dom.t -> t -> int -> bool

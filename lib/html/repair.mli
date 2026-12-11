(** What a browser builds differently from the tree lfm checked: the oracle of 6.1. lfm parses the
    bytes it ships with a real HTML5 parser and compares the result with its own tree; where they
    part, visitors get another page than the one every rule saw.

    Compared as structure: elements by name (case aside) and attribute names, text runs by place.
    Spaces between elements, comments and doctypes do not count, and an element whose start tag is
    optional (html, head, body, tbody, colgroup) stands for its children wherever the page did not
    write it. The bodies of raw-text elements (noscript, iframe, xmp, noembed, noframes, plaintext,
    with scripting on as in a browser) are not compared. *)

type kind =
  | Moved of { element : string; parent : string }  (** The page's element is not kept there. *)
  | Text_moved of { parent : string }
  | Added of { element : string; parent : string }
      (** The browser has an element the page lacks. *)
  | Text_added of { parent : string }
  | Attributes of { element : string; added : string list; dropped : string list }
      (** The browser's attributes differ: those it has that the page does not write there ([added]:
          a repeated tag's, gone to the first), and the page's it has not. *)

type t = {
  path : string list;  (** Element names from the root to where it happens. *)
  kind : kind;
}

val first : ours:Html.node list -> browser:Html.node list -> t option
(** The first difference in document order; [None] when the browser builds what lfm checked. Later
    differences usually follow from the first, so only it is reported. *)

val align :
  matched:(int -> Html.at -> unit) -> ours:Html.node list -> browser:Html.node list -> t option
(** {!first}, telling [matched i at] for each element of the browser's tree that is one of the
    page's, up to the first difference: [i] counts the browser's elements in pre-order, [at] is
    where the page's element was written. Elements the browser implied are not told. *)

val message : t -> string * string
(** What happens, and the fix. *)

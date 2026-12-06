type t = int

(* The elements of the HTML standard, obsolete ones a page may still contain, and the two foreign
   roots. Order is irrelevant; index 0 is reserved for every other name. *)
let names =
  [|
    "";
    "a"; "abbr"; "acronym"; "address"; "applet"; "area"; "article"; "aside"; "audio"; "b"; "base";
    "basefont"; "bdi"; "bdo"; "bgsound"; "big"; "blink"; "blockquote"; "body"; "br"; "button";
    "canvas"; "caption"; "center"; "cite"; "code"; "col"; "colgroup"; "data"; "datalist"; "dd";
    "del"; "details"; "dfn"; "dialog"; "dir"; "div"; "dl"; "dt"; "em"; "embed"; "fieldset";
    "figcaption"; "figure"; "font"; "footer"; "form"; "frame"; "frameset"; "h1"; "h2"; "h3"; "h4";
    "h5"; "h6"; "head"; "header"; "hgroup"; "hr"; "html"; "i"; "iframe"; "image"; "img"; "input";
    "ins"; "isindex"; "kbd"; "keygen"; "label"; "legend"; "li"; "link"; "listing"; "main"; "map";
    "mark"; "marquee"; "math"; "menu"; "menuitem"; "meta"; "meter"; "multicol"; "nav"; "nextid";
    "nobr"; "noembed"; "noframes"; "noscript"; "object"; "ol"; "optgroup"; "option"; "output"; "p";
    "param"; "picture"; "plaintext"; "pre"; "progress"; "q"; "rb"; "rp"; "rt"; "rtc"; "ruby"; "s";
    "samp"; "script"; "search"; "section"; "select"; "selectedcontent"; "slot"; "small"; "source";
    "spacer"; "span"; "strike"; "strong"; "style"; "sub"; "summary"; "sup"; "svg"; "table"; "tbody";
    "td"; "template"; "textarea"; "tfoot"; "th"; "thead"; "time"; "title"; "tr"; "track"; "tt";
    "u"; "ul"; "var"; "video"; "wbr"; "xmp";
  |]
[@@ocamlformat "disable"]

let count = Array.length names
let other = 0

let table =
  let t = Hashtbl.create (2 * count) in
  Array.iteri (fun i n -> if i > 0 then Hashtbl.replace t n i) names;
  t

let of_name n = match Hashtbl.find_opt table n with Some i -> i | None -> other

let v n =
  match Hashtbl.find_opt table n with Some i -> i | None -> invalid_arg ("Tag.v: no element " ^ n)

let to_int t = t

let%test "every name has its own tag; any other name is other" =
  let seen = Hashtbl.create count in
  Array.for_all
    (fun n ->
      n = ""
      || (not (Hashtbl.mem seen (of_name n)))
         &&
         (Hashtbl.replace seen (of_name n) ();
          of_name n <> other && v n = of_name n))
    names
  && of_name "my-widget" = other
  && of_name "DIV" = other
  && match v "dvi" with exception Invalid_argument _ -> true | _ -> false

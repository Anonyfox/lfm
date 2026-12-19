(* What the browser builds differently from the tree lfm checked (6.1, the oracle): the first place
   the two trees part, compared as structure. Elements are compared by name (case aside, as the parser
   corrects SVG's case) and attribute names; a run of text counts as one, whatever it says; spaces
   between elements, comments and doctypes do not count. An element the browser implies because its
   start tag is optional (html, head, body, tbody, colgroup) stands for its children, wherever the
   page did not write it. The bodies of the elements browsers read as raw text are not compared. *)

type kind =
  | Moved of { element : string; parent : string }
  | Text_moved of { parent : string }
  | Added of { element : string; parent : string }
  | Text_added of { parent : string }
  | Attributes of { element : string; added : string list; dropped : string list }

type t = { path : string list; kind : kind }

let lower = String.lowercase_ascii
let space c = c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\012'

(* The compare runs on every page lfm ships, so it walks both trees without allocating as it
   steps: no closures, no options, no lists per level. *)

let rec same_from a b i =
  i = String.length a
  || (Char.lowercase_ascii a.[i] = Char.lowercase_ascii b.[i] && same_from a b (i + 1))

(* Names compared as the parser reads them: case aside. *)
let eq_ci a b = String.length a = String.length b && same_from a b 0

(* The parser implies these where their start tag is missing. *)
let optional_start n =
  eq_ci n "html" || eq_ci n "head" || eq_ci n "body" || eq_ci n "tbody" || eq_ci n "colgroup"

(* With scripting on, as in a browser, these hold raw text: what a page writes inside is not
   elements to the browser, and is not compared. *)
let raw_text n =
  eq_ci n "noscript" || eq_ci n "iframe" || eq_ci n "xmp" || eq_ci n "noembed" || eq_ci n "noframes"
  || eq_ci n "plaintext"

let table_part n =
  eq_ci n "table" || eq_ci n "tbody" || eq_ci n "thead" || eq_ci n "tfoot" || eq_ci n "tr"

let rec has k = function [] -> false | (k', _) :: rest -> eq_ci k k' || has k rest
let rec all_in a b = match a with [] -> true | (k, _) :: rest -> has k b && all_in rest b

(* The same attribute names, case aside. Neither side repeats a name (lfm refuses a repeated one,
   the parser drops it), so equal counts and one direction of membership make equal sets. *)
let same_attrs a b = List.compare_lengths a b = 0 && all_in a b

(* A cursor over one level of one tree: the nodes still to come ([here]), and the rest of the lists
   it entered to get there ([up]: an origin mark's children, or an implied wrapper's). [advance]
   moves it to the next thing compared, an element or a run of text that is not all spaces, and
   records it in the fields. A run continues across comments and the end of an origin mark, as the
   parser joins text there too. *)
type at = Done | Text | Elem

type cursor = {
  mutable here : Html.node list;
  mutable up : Html.node list list;
  mutable at : at;
  mutable name : string;
  mutable attrs : Html.Attr.t;
  mutable kids : Html.node list;
  mutable el_at : Html.at;
}

let enter c nodes =
  (match c.here with [] -> () | rest -> c.up <- rest :: c.up);
  c.here <- nodes

let rec advance c =
  match c.here with
  | [] -> (
      match c.up with
      | [] -> c.at <- Done
      | l :: rest ->
          c.here <- l;
          c.up <- rest;
          advance c)
  | n :: rest -> (
      c.here <- rest;
      match n with
      | Html.Element { name; attrs; children; at; _ } ->
          c.at <- Elem;
          c.name <- name;
          c.attrs <- attrs;
          c.kids <- children;
          c.el_at <- at
      | Html.Origin (_, kids) | Html.Verbatim (_, kids) ->
          enter c kids;
          advance c
      | Html.Comment _ | Html.Doctype _ | Html.Raw _ -> advance c
      | Html.Text s -> run c (not (String.for_all space s)))

and run c seen =
  match c.here with
  | [] -> (
      match c.up with
      | [] -> c.at <- (if seen then Text else Done)
      | l :: rest ->
          c.here <- l;
          c.up <- rest;
          run c seen)
  | n :: rest -> (
      match n with
      | Html.Text s ->
          c.here <- rest;
          run c (seen || not (String.for_all space s))
      | Html.Comment _ | Html.Doctype _ | Html.Raw _ ->
          c.here <- rest;
          run c seen
      | Html.Origin (_, kids) | Html.Verbatim (_, kids) ->
          c.here <- rest;
          enter c kids;
          run c seen
      | Html.Element _ -> if seen then c.at <- Text else advance c)

let cursor () =
  { here = []; up = []; at = Done; name = ""; attrs = []; kids = []; el_at = Html.nowhere }

(* Elements in a list of nodes, all levels down: what a skipped subtree holds. *)
let rec elements acc = function
  | [] -> acc
  | Html.Element { children; _ } :: rest -> elements (elements (acc + 1) children) rest
  | (Html.Origin (_, kids) | Html.Verbatim (_, kids)) :: rest -> elements (elements acc kids) rest
  | _ :: rest -> elements acc rest

(* The first difference, inside the elements named in [path] (outermost first), with what the page
   has there ([o]) and what the browser has ([b]). Text the browser has where the page has a table
   part came out of it. *)
let describe path o b =
  let parent = match List.rev path with p :: _ -> p | [] -> "the document" in
  let kind =
    match (o.at, b.at) with
    | Elem, Text when table_part o.name -> Text_moved { parent = lower o.name }
    | Elem, Elem when table_part o.name && not (table_part b.name) ->
        Moved { element = lower b.name; parent = lower o.name }
    | Elem, _ -> Moved { element = lower o.name; parent }
    | Text, _ -> Text_moved { parent }
    | Done, Elem -> Added { element = lower b.name; parent }
    | Done, (Text | Done) -> Text_added { parent }
  in
  { path; kind }

let compare ~matched ~ours ~browser =
  (* The browser's elements are met in pre-order: [seen] counts them. *)
  let seen = ref 0 in
  (* One cursor pair per depth, made when the walk first goes that deep and reused after. *)
  let pairs = ref [||] in
  let pair d =
    if d >= Array.length !pairs then
      pairs :=
        Array.init
          (max 16 (2 * d))
          (fun i -> if i < Array.length !pairs then !pairs.(i) else (cursor (), cursor ()));
    !pairs.(d)
  in
  let names = ref [||] in
  let path d = List.init d (fun i -> lower !names.(i)) in
  let push d name =
    if d >= Array.length !names then
      names :=
        Array.init (max 16 (2 * d)) (fun i -> if i < Array.length !names then !names.(i) else "");
    !names.(d) <- name
  in
  (* The level at depth [d], from its two node lists. *)
  let rec level d ours browser =
    let o, b = pair d in
    o.here <- ours;
    o.up <- [];
    b.here <- browser;
    b.up <- [];
    advance o;
    advance b;
    step d o b
  and step d o b =
    match (o.at, b.at) with
    | Done, Done -> None
    | Elem, Elem when eq_ci o.name b.name -> (
        matched !seen o.el_at;
        incr seen;
        if not (same_attrs o.attrs b.attrs) then
          let only a b = List.filter_map (fun (k, _) -> if has k b then None else Some k) a in
          Some
            {
              path = path d @ [ lower o.name ];
              kind =
                Attributes
                  {
                    element = lower o.name;
                    added = only b.attrs o.attrs;
                    dropped = only o.attrs b.attrs;
                  };
            }
        else
          match
            if raw_text o.name then (
              seen := elements !seen b.kids;
              None)
            else (
              push d o.name;
              level (d + 1) o.kids b.kids)
          with
          | Some _ as r -> r
          | None ->
              advance o;
              advance b;
              step d o b)
    | Text, Text ->
        advance o;
        advance b;
        step d o b
    | _, Elem when optional_start b.name ->
        incr seen;
        enter b b.kids;
        advance b;
        step d o b
    | _ -> Some (describe (path d) o b)
  in
  level 0 ours browser

let%fixture first ~ours ~browser = compare ~matched:(fun _ _ -> ()) ~ours ~browser
let align ~matched ~ours ~browser = compare ~matched ~ours ~browser

let message r =
  let at = String.concat " > " r.path in
  let at = if at = "" then "" else " (at " ^ at ^ ")" in
  match r.kind with
  | Moved { element; parent = "p" } ->
      ( Printf.sprintf
          "A <p> cannot contain a <%s>: the browser ends the paragraph where the <%s> starts%s."
          element element at,
        Printf.sprintf "Make the <p> a <div>, or close the paragraph before the <%s>." element )
  | Moved { element; parent = "head" } ->
      ( Printf.sprintf
          "<%s> cannot be in <head>: the browser ends the head there and moves it, and all that \
           follows, into <body>%s."
          element at,
        Printf.sprintf
          "Keep only metadata in <head> (title, meta, link, style, script, base, template); put \
           <%s> in <body>."
          element )
  | Moved { element = "a"; _ } when List.mem "a" r.path ->
      ( Printf.sprintf
          "A link cannot contain another link: the browser ends the outer <a> before the inner \
           one%s."
          at,
        "Take the inner link out, or make the outer one a <div> with a single link inside." )
  | Moved { element = "form"; _ } when List.mem "form" r.path ->
      ( Printf.sprintf
          "A form cannot contain another form: the browser ignores the inner <form> tag%s." at,
        "Close the outer form first, or merge the two into one." )
  | Moved { element; parent } when table_part parent ->
      ( Printf.sprintf
          "<%s> directly inside <%s> is moved before the table by the browser: only rows and cells \
           belong there%s."
          element parent at,
        "Put it inside a <td>, <th> or <caption>, or outside the table." )
  | Moved { element; parent } ->
      ( Printf.sprintf
          "The browser does not keep <%s> inside <%s>: it closes or rearranges the elements here, \
           so visitors get another page than the one lfm checked%s."
          element parent at,
        Printf.sprintf "Nest the elements as HTML allows: look up what <%s> may contain." parent )
  | Text_moved { parent } when table_part parent ->
      ( Printf.sprintf "Text directly inside <%s> is moved before the table by the browser%s."
          parent at,
        "Put the text inside a <td>, <th> or <caption>." )
  | Text_moved { parent } ->
      ( Printf.sprintf "The browser does not keep this text inside <%s>%s." parent at,
        Printf.sprintf "Nest the text as HTML allows: look up what <%s> may contain." parent )
  | Added { element; parent } ->
      ( Printf.sprintf "The browser adds a <%s> inside <%s> that the page does not have%s." element
          parent at,
        Printf.sprintf "Write the <%s> yourself, or nest the elements as HTML expects." element )
  | Text_added { parent } ->
      ( Printf.sprintf "The browser moves text into <%s> here%s." parent at,
        "Nest the text as HTML allows." )
  | Attributes { element; added; dropped = [] } ->
      ( Printf.sprintf
          "The browser gives <%s> attributes the page does not write there (%s): a repeated <%s> \
           tag's attributes go to the first%s."
          element (String.concat ", " added) element at,
        Printf.sprintf "Write <%s> once, with all its attributes." element )
  | Attributes { element; added; dropped } ->
      ( Printf.sprintf
          "The browser reads the attributes of <%s> otherwise than the page writes them: %s%s%s."
          element
          (Lfm_base.Text.list_and (List.map (fun a -> a ^ " is lost") dropped))
          (if added = [] then "" else "; it has " ^ String.concat ", " added ^ " instead")
          at,
        "Write the attributes as HTML reads them; if the page's markup is right, report it to lfm \
         with the template." )

(* ── Tests: browser trees written by hand; the real parser's are tested where lfm compiles ── *)

let%fixture el ?(attrs = []) name kids =
  Html.el ~attrs:(List.map (fun k -> (k, Some "")) attrs) name kids

let%fixture t s = Html.source_text s

let%test "the same structure, implied wrappers and spaces aside, is no repair" =
  let ours =
    [
      Html.doctype "doctype html";
      el "title" [ t "T" ];
      t "\n";
      el "p" [ t "a"; Html.comment "c"; t "b" ];
    ]
  in
  let browser =
    [
      Html.doctype "DOCTYPE html";
      el "html"
        [ el "head" [ el "title" [ t "T" ] ]; t "\n"; el "body" [ el "p" [ t "a"; t "b" ] ] ];
    ]
  in
  first ~ours ~browser = None
  && first
       ~ours:[ el "table" [ el "tr" [ el "td" [] ] ] ]
       ~browser:[ el "table" [ el "tbody" [ el "tr" [ el "td" [] ] ] ] ]
     = None

let%test "a block inside a paragraph is found, with its path" =
  let ours = [ el "body" [ el "p" [ t "a"; el "div" [ t "b" ] ] ] ] in
  let browser = [ el "body" [ el "p" [ t "a" ]; el "div" [ t "b" ]; el "p" [] ] ] in
  match first ~ours ~browser with
  | Some { path = [ "body"; "p" ]; kind = Moved { element = "div"; parent = "p" } } as r ->
      Lfm_base.Text.contains (fst (message (Option.get r))) "ends the paragraph"
  | _ -> false

let%test "text in a table outside a cell is found where it leaves" =
  let ours = [ el "table" [ t "x"; el "tr" [] ] ] in
  let browser = [ t "x"; el "table" [ el "tbody" [ el "tr" [] ] ] ] in
  match first ~ours ~browser with
  | Some { kind = Text_moved { parent = "table" }; _ } -> true
  | _ -> false

let%test "the raw-text elements a browser reads as text are not compared" =
  first ~ours:[ el "noscript" [ el "img" [] ] ] ~browser:[ el "noscript" [ Html.raw "<img>" ] ]
  = None

let%test "repeated attributes merged into the first tag are found" =
  match
    first
      ~ours:[ el ~attrs:[ "class" ] "body" [] ]
      ~browser:[ el ~attrs:[ "class"; "id" ] "body" [] ]
  with
  | Some ({ kind = Attributes { element = "body"; added = [ "id" ]; dropped = [] }; _ } as r) ->
      Lfm_base.Text.contains (fst (message r)) "(id)"
      && Lfm_base.Text.contains (fst (message r)) "repeated <body> tag"
  | _ -> false

let%test "content the browser adds, or the page lacks, is found" =
  (match first ~ours:[] ~browser:[ el "p" [] ] with
    | Some { kind = Added { element = "p"; parent = "the document" }; _ } -> true
    | _ -> false)
  &&
  match first ~ours:[ el "p" [] ] ~browser:[] with
  | Some { kind = Moved { element = "p"; _ }; _ } -> true
  | _ -> false

let%test "origin marks are seen through, text runs across their ends, names compare case aside" =
  first
    ~ours:
      [
        Html.origin "part.html" [ t "a"; Html.origin "inner.html" [ t "b" ] ];
        t "c";
        el "foreignObject" [];
      ]
    ~browser:[ t "abc"; el "foreignobject" [] ]
  = None

let%test "a difference deep down is found with its whole path, however deep" =
  let rec nest n leaf = if n = 0 then leaf else [ el "div" (nest (n - 1) leaf) ] in
  match first ~ours:(nest 100 [ el "p" [] ]) ~browser:(nest 100 [ el "span" [] ]) with
  | Some { path; kind = Moved { element = "p"; parent = "div" } } ->
      List.length path = 100 && List.for_all (( = ) "div") path
  | _ -> false

let%test "alignment tells each browser element the page wrote, by pre-order index" =
  let at line = { Html.file = "page.html"; line } in
  let mine line name kids = Html.el ~at:(at line) name kids in
  let told = ref [] in
  let r =
    align
      ~matched:(fun i a -> told := (i, a.Html.line) :: !told)
      ~ours:
        [
          mine 1 "title" [ t "T" ]; mine 2 "noscript" [ el "img" [] ]; mine 3 "p" [ mine 4 "b" [] ];
        ]
      ~browser:
        [
          el "html"
            [
              el "head" [ el "title" [ t "T" ]; el "noscript" [ el "img" [] ] ];
              el "body" [ el "p" [ el "b" [] ] ];
            ];
        ]
  in
  r = None && List.rev !told = [ (2, 1); (3, 2); (6, 3); (7, 4) ]

let%test "attributes the browser reads otherwise are named, not blamed on a repeated tag" =
  match
    first ~ours:[ el ~attrs:[ "xmlns" ] "svg" [] ] ~browser:[ el ~attrs:[ "x:xmlns" ] "svg" [] ]
  with
  | Some ({ kind = Attributes { dropped = [ "xmlns" ]; added = [ "x:xmlns" ]; _ }; _ } as r) ->
      let m = fst (message r) in
      Lfm_base.Text.contains m "xmlns is lost" && not (Lfm_base.Text.contains m "repeated")
  | _ -> false

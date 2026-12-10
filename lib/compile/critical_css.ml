(* Critical CSS: a page that blocks on stylesheet files gets the rules its first screen needs inline
   and loads the files without blocking, when a layout with the inline rules alone shows the same
   first screen. The style model computes the split (Lfm_native.Style.critical); this is what is
   asked of it and what is done with its answer. *)
open Lfm_base
module Html = Lfm_html.Html
module A = Html.Attr

(* How a split link loads: as print, switched to every medium once it has arrived. *)
let onload = "this.media='all'"
let async_link attrs = A.get attrs "media" = Some "print" && A.get attrs "onload" = Some onload

(* The stylesheets the page blocks on: each <link rel=stylesheet> of its head for every medium,
   to a file the build serves ([local] holds its absolute URL), in order. *)
let blocking ~base ~local tree =
  let rec head = function
    | [] -> []
    | Html.Element { name = "html"; children; _ } :: _ -> head children
    | Html.Element { name = "head"; children; _ } :: _ -> children
    | Html.Origin (_, l) :: rest -> ( match head l with [] -> head rest | h -> h)
    | _ :: rest -> head rest
  in
  let rec links = function
    | [] -> []
    | Html.Element { name = "link"; attrs; _ } :: rest
      when List.mem "stylesheet" (A.tokens attrs "rel")
           && (match A.get attrs "media" with None | Some ("all" | "screen") -> true | _ -> false)
           && not (async_link attrs) -> (
        match Option.map (fun h -> Href.parse ~base h) (A.get attrs "href") with
        | Some (Ok u) when local (Href.href u) -> Href.href u :: links rest
        | _ -> links rest)
    | Html.Origin (_, l) :: rest -> links l @ links rest
    | _ :: rest -> links rest
  in
  links (head tree)

(* The head rewritten: the critical rules before the first blocking link, each blocking link loaded
   without blocking, and for readers without scripts the links as they were. *)
let rewrite ~base ~sheets css tree =
  let first = ref true in
  (* The head's own links, through origins: a link inside any other element blocks nothing. *)
  let rec links nodes =
    List.concat_map
      (function
        | Html.Element ({ name = "link"; attrs; _ } as e) as n
          when List.mem "stylesheet" (A.tokens attrs "rel")
               && (not (async_link attrs))
               &&
               match A.get attrs "href" with
               | Some h -> (
                   match Href.parse ~base h with
                   | Ok u -> List.mem (Href.href u) sheets
                   | Error _ -> false)
               | None -> false ->
            let style =
              if !first then (
                first := false;
                [ Html.el "style" [ Html.raw (Assets.safe_inline ~tag:"style" css) ] ])
              else []
            in
            let async = Html.with_attrs n (A.set "onload" onload (A.set "media" "print" e.attrs)) in
            style @ [ async; Html.el "noscript" [ n ] ]
        | Html.Origin (o, l) -> [ Html.origin o (links l) ]
        | n -> [ n ])
      nodes
  in
  let rec go nodes =
    List.map
      (function
        | Html.Element { name = "head"; children; _ } as n -> Html.with_children n (links children)
        | Html.Element { name = "html"; children; _ } as n -> Html.with_children n (go children)
        | Html.Origin (o, l) -> Html.origin o (go l)
        | n -> n)
      nodes
  in
  go tree

(* The elements of a sibling list, through origins; text and comments are no elements. *)
let rec elements = function
  | [] -> []
  | (Html.Element _ as e) :: rest -> e :: elements rest
  | Html.Origin (_, l) :: rest -> elements l @ elements rest
  | _ :: rest -> elements rest

exception Unaligned

let align ~base ~sheets ~before ~after =
  let split = function
    | Html.Element { name = "link"; attrs; _ } when async_link attrs -> (
        match Option.map (fun h -> Href.parse ~base h) (A.get attrs "href") with
        | Some (Ok u) -> List.mem (Href.href u) sheets
        | _ -> false)
    | _ -> false
  in
  (* What [rewrite] put beside a split link: the critical rules before the first, the link as it
     was after each. *)
  let inserted ~prev ~next = function
    | Html.Element { name = "style"; _ } -> Option.fold ~none:false ~some:split next
    | Html.Element { name = "noscript"; _ } -> Option.fold ~none:false ~some:split prev
    | _ -> false
  in
  let from = ref [] and names = ref [] and old = ref 0 in
  let rec fresh = function
    | Html.Element { name; children; _ } ->
        from := -1 :: !from;
        names := name :: !names;
        List.iter fresh (elements children)
    | _ -> ()
  in
  let rec siblings ~prev olds news =
    match (olds, news) with
    | [], [] -> ()
    | _, n :: rest when inserted ~prev ~next:(List.nth_opt rest 0) n ->
        fresh n;
        siblings ~prev:(Some n) olds rest
    | Html.Element o :: orest, (Html.Element e as n) :: rest when String.equal o.name e.name ->
        from := !old :: !from;
        names := e.name :: !names;
        incr old;
        siblings ~prev:None (elements o.children) (elements e.children);
        siblings ~prev:(Some n) orest rest
    | _ -> raise Unaligned
  in
  match siblings ~prev:None (elements before) (elements after) with
  | () -> Some (Array.of_list (List.rev !from), Array.of_list (List.rev !names))
  | exception Unaligned -> None

(* What the split said, as findings of the page. *)
let findings ~file = function
  | Lfm_native.Style.Kept why when Text.contains why "with only the critical rules" ->
      [
        Rule.at Compile_rules.critical file
          ("The page's stylesheet keeps blocking its first paint: " ^ why ^ ".")
          ~fix:
            "Let the first screen's layout depend only on its own elements' rules: give the grid \
             column or flex item that sets it a size of its own.";
      ]
  | Kept _ | Split _ -> []
  | Failed e ->
      [
        Rule.at Compile_rules.engine file
          ("The critical CSS pass failed: " ^ e)
          ~fix:"Report this to lfm with the page.";
      ]

let%test "align: the rewrite's insertions found by place, an author's own noscript kept as theirs" =
  let base = Result.get_ok (Href.parse "https://x.dev/") in
  let link href = Html.element "link" [ ("rel", "stylesheet"); ("href", href) ] in
  let page head = [ Html.el "html" [ Html.el "head" head; Html.el "body" [ Html.el "p" [] ] ] ] in
  let before =
    page
      [
        link "/a.css";
        Html.el "noscript" [ link "/a.css" ];
        link "/b.css";
        Html.el "style" [ Html.raw "p{}" ];
      ]
  in
  let sheets = [ "https://x.dev/a.css"; "https://x.dev/b.css" ] in
  let after = rewrite ~base ~sheets "p{color:red}" before in
  match align ~base ~sheets ~before ~after with
  | Some (from, names) ->
      (* html head [style] link [noscript link] noscript link link [noscript link] style body p *)
      Array.to_list names
      = [
          "html";
          "head";
          "style";
          "link";
          "noscript";
          "link";
          "noscript";
          "link";
          "link";
          "noscript";
          "link";
          "style";
          "body";
          "p";
        ]
      && Array.to_list from = [ 0; 1; -1; 2; -1; -1; 3; 4; 5; -1; -1; 6; 7; 8 ]
      && align ~base ~sheets ~before ~after:before
         = Some
             ( Array.init 9 Fun.id,
               [| "html"; "head"; "link"; "noscript"; "link"; "link"; "style"; "body"; "p" |] )
      && align ~base ~sheets ~before ~after:(page []) = None
  | None -> false

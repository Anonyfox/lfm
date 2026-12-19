(* linkParams: query parameters added to every link that starts with one of the config's URL
   prefixes, written before the checks read the page, so the links checked are the links that ship.
   Parameters a link already has stay as the author wrote them; a raw region ships as written. *)
open Lfm_base
module H = Lfm_html.Html

(* Prefixes and their parameters, longest prefix first: the most specific one tags a link. *)
type rules = (string * (string * string) list) list

let scalar = function
  | `String s -> Some s
  | `Int i -> Some (string_of_int i)
  | `Float f -> Some (Printf.sprintf "%g" f)
  | `Bool b -> Some (string_of_bool b)
  | _ -> None

let rules_of (j : Json.t) : rules =
  match j with
  | `Assoc prefixes ->
      List.filter_map
        (fun (prefix, params) ->
          match params with
          | `Assoc ps -> (
              match
                List.filter_map
                  (fun (n, v) ->
                    match scalar v with Some s when s <> "" -> Some (n, s) | _ -> None)
                  ps
              with
              | [] -> None
              | ps -> Some (prefix, ps))
          | _ -> None)
        prefixes
      |> List.stable_sort (fun (a, _) (b, _) -> compare (String.length b) (String.length a))
  | _ -> []

(* The URL with each parameter its query does not name yet, before any fragment. *)
let tag params url =
  let base, frag =
    match String.index_opt url '#' with
    | Some i -> (String.sub url 0 i, String.sub url i (String.length url - i))
    | None -> (url, "")
  in
  let query =
    match String.index_opt base '?' with
    | Some i -> String.sub base (i + 1) (String.length base - i - 1)
    | None -> ""
  in
  let named =
    List.map
      (fun kv ->
        let n = match String.index_opt kv '=' with Some i -> String.sub kv 0 i | None -> kv in
        Option.value ~default:n (Href.form_decode n))
      (String.split_on_char '&' query)
  in
  match List.filter (fun (n, _) -> not (List.mem n named)) params with
  | [] -> None
  | extra ->
      let sep =
        if not (String.contains base '?') then "?"
        else if String.ends_with ~suffix:"?" base || String.ends_with ~suffix:"&" base then ""
        else "&"
      in
      Some
        (base ^ sep
        ^ String.concat "&"
            (List.map
               (fun (n, v) ->
                 Href.percent_encode_component n ^ "=" ^ Href.percent_encode_component v)
               extra)
        ^ frag)

let apply (rules : rules) html =
  if rules = [] then (html, [])
  else
    let changed = ref [] in
    let rec go nodes =
      List.map
        (function
          | H.Element e as n when e.name = "a" || e.name = "area" -> (
              let n = H.with_children n (go e.children) in
              match H.Attr.get e.attrs "href" with
              | None -> n
              | Some href -> (
                  let href = String.trim href in
                  match
                    List.find_opt (fun (prefix, _) -> String.starts_with ~prefix href) rules
                  with
                  | None -> n
                  | Some (_, params) -> (
                      match tag params href with
                      | None -> n
                      | Some u ->
                          changed := (u, href) :: !changed;
                          H.with_attrs n (H.Attr.set "href" u e.attrs))))
          | H.Element e as n -> H.with_children n (go e.children)
          | H.Origin (o, l) -> H.origin o (go l)
          | n -> n)
        nodes
    in
    let out = go html in
    (out, List.rev !changed)

let place env ~file page html =
  match page with
  | Lfm_tmpl.Value.Map m -> (
      match List.assoc_opt Lfm_site.Schema.Key.link_params m with
      | None | Some Lfm_tmpl.Value.None_ -> Ok (html, [], [])
      | Some v -> (
          match
            Jsonld.templated ~rule:Lfm_tmpl.Tmpl_rules.empty env ~file
              ~key:Lfm_site.Schema.Key.link_params v
          with
          | j, warnings, [] ->
              let html, n = apply (rules_of j) html in
              Ok (html, n, warnings)
          | _, _, errors -> Error errors))
  | _ -> Ok (html, [], [])

(* ── Tests ── *)

let%test "a link gets each parameter its query lacks, before the fragment, encoded" =
  tag [ ("src", "/a b/"); ("ref", "x&y") ] "https://s.dev/p#buy"
  = Some "https://s.dev/p?src=/a%20b/&ref=x%26y#buy"
  && tag [ ("src", "x") ] "https://s.dev/p?a=1" = Some "https://s.dev/p?a=1&src=x"
  && tag [ ("src", "x") ] "https://s.dev/p?src=mine" = None
  && tag [ ("src", "x") ] "https://s.dev/p?" = Some "https://s.dev/p?src=x"

let%test
    "the longest matching prefix tags a link; others and raw regions stay; each change is told \
     with the address as written" =
  let a href = H.el "a" ~attrs:[ ("href", Some href) ] [ H.source_text "x" ] in
  let rules =
    rules_of
      (`Assoc
         [
           ("https://s.dev/", `Assoc [ ("src", `String "site") ]);
           ("https://s.dev/buy/", `Assoc [ ("src", `String "buy"); ("empty", `String "") ]);
         ])
  in
  let out, changed =
    apply rules
      [
        a "https://s.dev/buy/1";
        a "https://s.dev/about";
        a "https://other.dev/";
        H.verbatim {|<a href="https://s.dev/x">x</a>|} [ a "https://s.dev/x" ];
      ]
  in
  changed
  = [
      ("https://s.dev/buy/1?src=buy", "https://s.dev/buy/1");
      ("https://s.dev/about?src=site", "https://s.dev/about");
    ]
  && H.to_string out
     = {|<a href="https://s.dev/buy/1?src=buy">x</a><a href="https://s.dev/about?src=site">x</a><a href="https://other.dev/">x</a><a href="https://s.dev/x">x</a>|}

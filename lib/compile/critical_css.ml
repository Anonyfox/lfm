(* Critical CSS: a page that blocks on stylesheet files gets the rules its first screen needs inline
   and loads the files without blocking, when a layout with the inline rules alone shows the same
   first screen. *)
open Lfm_base
module Html = Lfm_html.Html
module A = Html.Attr

type page = { file : string; url : string; tree : Html.node list }

let memo : (Lfm_native.Critical.answer, string) result Memo.t = Memo.create ()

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
  let rec go nodes =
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
        | Html.Element e as n -> [ Html.with_children n (go e.children) ]
        | Html.Origin (o, l) -> [ Html.origin o (go l) ]
        | n -> [ n ])
      nodes
  in
  go tree

let loaded tree =
  let rec go nodes =
    List.map
      (function
        | Html.Element ({ name = "link"; attrs; _ } as _e) as n when async_link attrs ->
            Html.with_attrs n (A.set "media" "all" attrs)
        | Html.Element e as n -> Html.with_children n (go e.children)
        | Html.Origin (o, l) -> Html.origin o (go l)
        | n -> n)
      nodes
  in
  go tree

let run ?(par = Lfm_par.sequential) ~scope ~(files : Lfm_native.Style.file list) pages =
  let local =
    let t = Hashtbl.create 16 in
    List.iter (fun (f : Lfm_native.Style.file) -> Hashtbl.replace t f.url ()) files;
    fun url -> Hashtbl.mem t url && Filename.check_suffix (List.hd (String.split_on_char '?' url)) ".css"
  in
  (* Everything an answer depends on besides the page: the files the pages load. *)
  let loose =
    Digest.string
      (String.concat "\000"
         (List.concat_map (fun (f : Lfm_native.Style.file) -> [ f.url; Digest.string f.data ]) files))
  in
  let candidates =
    List.map
      (fun p ->
        match Href.parse p.url with
        | Ok base -> (
            match blocking ~base ~local p.tree with
            | [] -> (p, None)
            | sheets ->
                let html = Html.compact p.tree in
                let key = Digest.to_hex (Digest.string (String.concat "\000" (p.url :: html :: loose :: sheets))) in
                (p, Some (base, sheets, html, key)))
        | Error _ -> (p, None))
      pages
  in
  let known = Hashtbl.create 16 in
  List.iter
    (function
      | _, Some (_, _, _, key) -> (
          match Memo.find memo ~scope key ~valid:(fun _ -> true) with
          | Some a -> Hashtbl.replace known key a
          | None -> ())
      | _ -> ())
    candidates;
  let asked =
    List.filter_map
      (function
        | p, Some (_, sheets, html, key) when not (Hashtbl.mem known key) ->
            Some (key, { Lfm_native.Critical.html; base = p.url; sheets })
        | _ -> None)
      candidates
  in
  let engine =
    match Lfm_native.Critical.split ~par ~files asked with
    | Ok answers ->
        List.iter
          (fun (key, a) ->
            Memo.add memo ~scope key a;
            Hashtbl.replace known key a)
          answers;
        []
    | Error e ->
        [ Rule.report Compile_rules.engine ("The critical CSS pass failed: " ^ e) ~fix:"Report this to lfm." ]
  in
  Memo.advance memo ~scope;
  let results =
    List.map
      (fun (p, c) ->
        match c with
        | None -> ((p.tree, false), [])
        | Some (base, sheets, _, key) -> (
            match Hashtbl.find_opt known key with
            | Some (Ok (Lfm_native.Critical.Split css)) -> ((rewrite ~base ~sheets css p.tree, true), [])
            | Some (Ok (Kept why)) when Text.contains why "with only the critical rules" ->
                ( (p.tree, false),
                  [
                    Rule.at Compile_rules.critical p.file
                      ("The page's stylesheet keeps blocking its first paint: " ^ why ^ ".")
                      ~fix:
                        "Let the first screen's layout depend only on its own elements' rules: give \
                         the grid column or flex item that sets it a size of its own.";
                  ] )
            | Some (Ok (Kept _)) | None -> ((p.tree, false), [])
            | Some (Error e) ->
                ( (p.tree, false),
                  [
                    Rule.at Compile_rules.engine p.file ("The critical CSS pass failed: " ^ e)
                      ~fix:"Report this to lfm with the page.";
                  ] )))
      candidates
  in
  (List.map fst results, engine @ List.concat_map snd results)
[@@ocamlformat "disable"]

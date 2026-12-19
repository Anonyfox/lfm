(* A page's language versions (section 4): the pages that share its translationKey, linked from its
   head with hreflang, and x-default for the version in the site's language. *)
open Lfm_base
module H = Lfm_html.Html
module V = Lfm_tmpl.Value

let field k = function V.Map m -> List.assoc_opt k m | _ -> None
let str k v = match field k v with Some (V.Str s) -> Some s | _ -> None
let translations page = match field "translations" page with Some (V.List l) -> l | _ -> []

let is_alternate attrs =
  H.Attr.get attrs "hreflang" <> None
  && List.exists (Text.equal_ci "alternate")
       (Text.words (Option.value ~default:"" (H.Attr.get attrs "rel")))

(* Links a template writes itself while lfm writes the page's versions. *)
let handwritten page html =
  if translations page = [] then []
  else
    let out = ref [] in
    let rec go = function
      | H.Element { name = "link"; attrs; at; _ } when is_alternate attrs ->
          out :=
            Rule.at Lfm_check.Site.hreflang at.file ~line:at.line
              "A handwritten hreflang link is in the template, beside the ones lfm writes from \
               translationKey."
              ~fix:"Delete it: every page with this translationKey is linked already."
            :: !out
      | H.Element { children; _ } | H.Origin (_, children) | H.Verbatim (_, children) ->
          List.iter go children
      | _ -> ()
    in
    List.iter go html;
    List.rev !out

let fill ~site ~page html =
  match translations page with
  | [] -> html
  | versions ->
      let link lang url =
        H.element "link" [ ("rel", "alternate"); ("hreflang", lang); ("href", url) ]
      in
      let each =
        List.filter_map
          (fun v ->
            match (str "language" v, str "url" v) with
            | Some l, Some u -> Some (link l u)
            | _ -> None)
          versions
      in
      let default =
        match str "language" site with
        | Some lang -> (
            match List.find_opt (fun v -> str "language" v = Some lang) versions with
            | Some v -> Option.map (link "x-default") (str "url" v)
            | None -> None)
        | None -> None
      in
      Head.insert ~after:(fun _ -> false) (each @ Option.to_list default) html

(* A translationKey group, read from each page's config: one language twice is an error, a key no
   other page holds a warning (a misspelt key links nothing). Reported for the pages in [report]. *)
let check ~report (pages : Lfm_site.Model.page_in list) =
  let module C = Lfm_site.Config in
  let key (p : Lfm_site.Model.page_in) =
    match C.get p.config [ Lfm_site.Schema.Key.translation_key ] with
    | Some ({ value = String k; _ } as c) -> Some (k, C.location c.origin)
    | _ -> None
  in
  let language (p : Lfm_site.Model.page_in) =
    match C.get p.config [ "language" ] with Some { value = String l; _ } -> Some l | _ -> None
  in
  let groups = Hashtbl.create 8 in
  List.iter (fun p -> Option.iter (fun (k, _) -> Hashtbl.add groups k p) (key p)) (List.rev pages);
  List.concat_map
    (fun (p : Lfm_site.Model.page_in) ->
      match key p with
      | Some (k, at) when report p.page -> (
          match Hashtbl.find_all groups k with
          | [ _ ] ->
              [
                Rule.report Lfm_check.Site.hreflang ~at
                  (Printf.sprintf "translationKey %s names no other page." (Text.quote k))
                  ~fix:
                    "Give each language version of this page the same translationKey, or remove \
                     the key.";
              ]
          | members -> (
              let earlier =
                List.find_opt
                  (fun (q : Lfm_site.Model.page_in) ->
                    q.page.path < p.page.path && language q = language p)
                  members
              in
              match earlier with
              | Some q ->
                  [
                    Rule.report Base_rules.config_invalid ~at
                      (Printf.sprintf
                         "This page and %s are both the %s version of translationKey %s."
                         q.page.path
                         (Option.value ~default:"unnamed-language" (language p))
                         (Text.quote k))
                      ~fix:
                        "Each version of a page is in its own language: set language, or the key.";
                  ]
              | None -> []))
      | _ -> [])
    pages

(* ── Tests ── *)

let%fixture version lang url =
  V.Map [ ("language", V.Str lang); ("url", V.Str url); ("title", V.Str lang) ]

let%fixture head () = H.el "html" [ H.el "head" [ H.el "title" [] ] ]

let%test "each version and x-default for the site's language; nothing without versions" =
  let page =
    V.Map
      [
        ( "translations",
          V.List [ version "de" "https://x.dev/de/preise/"; version "en" "https://x.dev/pricing/" ]
        );
      ]
  in
  H.to_string (fill ~site:(V.Map [ ("language", V.Str "en") ]) ~page [ head () ])
  = {|<html><head><title></title><link rel="alternate" hreflang="de" href="https://x.dev/de/preise/"><link rel="alternate" hreflang="en" href="https://x.dev/pricing/"><link rel="alternate" hreflang="x-default" href="https://x.dev/pricing/"></head></html>|}
  && H.to_string (fill ~site:(V.Map []) ~page:(V.Map []) [ head () ])
     = "<html><head><title></title></head></html>"

let%test "a key alone warns; one language twice is an error at the later page" =
  let page path json =
    let config = Result.get_ok (Lfm_site.Config.parse ~file:("s" ^ path ^ "/lfm.json") json) in
    { Lfm_site.Model.page = { path; dir = "s" ^ path; products = [] }; config }
  in
  check
    ~report:(fun _ -> true)
    [
      page "/a" {|{"language":"en","translationKey":"k"}|};
      page "/b" {|{"language":"en","translationKey":"k"}|};
      page "/c" {|{"language":"de","translationKey":"k"}|};
      page "/d" {|{"language":"de","translationKey":"lonely"}|};
    ]
  |> List.map (fun (d : Diagnostic.t) -> d.message)
  = [
      "This page and /a are both the en version of translationKey \"k\".";
      "translationKey \"lonely\" names no other page.";
    ]

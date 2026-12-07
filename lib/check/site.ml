(* Site rules over summaries. A finding goes to the page where the conflict shows: the later page,
   with the first one named. *)
open Lfm_base

let duplicates =
  Rule.define "seo.duplicates" ~severity:Severity.Warning
    "Indexable pages have their own title, description and canonical URL."
    ~help:
      "Warns when two indexable pages share a title, a meta description or a canonical URL; pages \
       with noindex and error pages are left out. Search engines show one of such pages and drop \
       the other, and visitors cannot tell them apart in results. Give each page a title and \
       description that say what only it offers, and its own canonical URL (a page that points its \
       canonical at another on purpose should say noindex or be that page)."

let rules = [ duplicates ]

type item = {
  value : string;
  at : Diagnostic.location;
  page : string;  (** How messages name it. *)
}

type summary = {
  file : string;
  level : Rule_id.t -> Page.level option;
  indexable : bool;
  title : item option;
  description : item option;
  canonical : item option;
  identities : ([ `Organization | `Website ] * string * string list * Diagnostic.location) list;
  name : string;
}

let html d i n = (not (Dom.foreign d i)) && Dom.name d i = n
let rec in_head d i = i >= 0 && (html d i "head" || in_head d (Dom.parent d i))

let error_page file =
  let base = Filename.basename file in
  let stem =
    if base = "index.html" || base = "page.html" then Filename.basename (Filename.dirname file)
    else Filename.remove_extension base
  in
  stem = "error" || stem = "404"
  || String.length stem = 3
     && stem.[0] >= '4'
     && stem.[0] <= '5'
     && String.for_all (fun c -> c >= '0' && c <= '9') stem

let summarize c =
  let d = Ctx.dom c and page = Ctx.page c in
  let n = Dom.length d in
  let first p =
    let rec go i = if i >= n then None else if p i then Some i else go (i + 1) in
    go 0
  in
  (* A page is named by its URL's path when it has one: /blog/post-1/, not a file path. *)
  let name =
    match Option.bind page.url (fun u -> Result.to_option (Href.parse u)) with
    | Some u -> u.path
    | None -> page.file
  in
  let item i v = { value = v; at = Ctx.location c (Some i); page = name } in
  let title =
    Option.map
      (fun i -> item i (A11y.squash (Dom.text d i)))
      (first (fun i -> html d i "title" && in_head d i))
  in
  let meta name i =
    html d i "meta"
    && Text.equal_ci (String.trim (Option.value ~default:"" (Dom.attr d i "name"))) name
  in
  let description =
    Option.map
      (fun i -> item i (A11y.squash (Option.value ~default:"" (Dom.attr d i "content"))))
      (first (fun i -> meta "description" i && in_head d i))
  in
  let canonical =
    Option.bind
      (first (fun i ->
           html d i "link" && in_head d i
           && List.exists (Text.equal_ci "canonical")
                (A11y.words (Option.value ~default:"" (Dom.attr d i "rel")))))
      (fun i ->
        let href = String.trim (Option.value ~default:"" (Dom.attr d i "href")) in
        let base = Option.bind page.url (fun u -> Result.to_option (Href.parse u)) in
        match match base with Some b -> Href.parse ~base:b href | None -> Href.parse href with
        | Ok u -> Some (item i (Href.href (Href.without_fragment u)))
        | Error _ -> None)
  in
  let noindex_in s =
    List.exists
      (fun w -> Text.equal_ci w "noindex" || Text.equal_ci w "none")
      (List.map String.trim (String.split_on_char ',' s))
  in
  let robots =
    List.exists
      (fun i ->
        (meta "robots" i || meta "googlebot" i)
        && noindex_in (Option.value ~default:"" (Dom.attr d i "content")))
      (List.init n Fun.id)
    || List.exists
         (fun h ->
           noindex_in
             (match String.index_opt h ':' with
             | Some k when not (String.contains (String.sub h 0 k) ' ') ->
                 String.sub h (k + 1) (String.length h - k - 1)
             | _ -> h))
         page.robots_header
  in
  {
    file = page.file;
    level = page.level;
    indexable = (not robots) && not (error_page page.file);
    title;
    description;
    canonical;
    identities =
      List.map
        (fun (k, id, f, el) -> (k, id, f, Ctx.location c (Some el)))
        (Jsonld_rules.identities c);
    name;
  }

let report (s : summary) rule at m ~fix =
  match s.level (Rule.id rule) with
  | Some Page.Off -> None
  | Some (Page.On severity) -> Some (Rule.report rule ~severity ~at m ~fix)
  | None -> Some (Rule.report rule ~at m ~fix)

let check summaries =
  let out = ref [] in
  let add = function Some d -> out := d :: !out | None -> () in
  (* Duplicates among indexable pages: the first holder of each value, and each later one. *)
  List.iter
    (fun (what, get, fix) ->
      let seen = Hashtbl.create 64 in
      List.iter
        (fun s ->
          if s.indexable then
            match get s with
            | Some ({ value; at; _ } as it) when value <> "" -> (
                match Hashtbl.find_opt seen value with
                | Some (first : item) ->
                    add
                      (report s duplicates at
                         (Printf.sprintf "This page has the same %s as %s: %S." what first.page
                            value)
                         ~fix)
                | None -> Hashtbl.replace seen value it)
            | _ -> ())
        summaries)
    [
      ("title", (fun s -> s.title), "Write a title that says what only this page offers.");
      ("description", (fun s -> s.description), "Write a description of this page's own content.");
      ( "canonical URL",
        (fun s -> s.canonical),
        "Point the canonical at this page's own URL, or mark the copy noindex." );
    ];
  (* One @id, one entity: the first page's Organization and WebSite are the site's. *)
  let first = Hashtbl.create 4 and described = Hashtbl.create 8 and reported = Hashtbl.create 4 in
  List.iter
    (fun s ->
      let seen_here = Hashtbl.create 2 in
      List.iter
        (fun (kind, id, fields, at) ->
          let name = match kind with `Organization -> "Organization" | `Website -> "WebSite" in
          if not (Hashtbl.mem seen_here kind) then begin
            Hashtbl.replace seen_here kind ();
            match Hashtbl.find_opt first kind with
            | None -> Hashtbl.replace first kind (id, s.name)
            | Some (id0, page0) when id0 <> id && not (Hashtbl.mem reported kind) ->
                Hashtbl.replace reported kind ();
                add
                  (report s Jsonld_rules.graph at
                     (Printf.sprintf "This page's %s @id %S differs from %S on %s." name id id0
                        page0)
                     ~fix:
                       (Printf.sprintf
                          "Use one absolute %s @id on every page, best from lfm-root.json's jsonld."
                          name))
            | Some _ -> ()
          end;
          if kind = `Organization then
            match Hashtbl.find_opt described id with
            | None -> Hashtbl.replace described id (fields, s.name, s.file)
            | Some (f0, page0, file0) ->
                if
                  file0 <> s.file
                  && List.exists2 (fun a b -> a <> "" && b <> "" && a <> b) f0 fields
                then
                  add
                    (report s Jsonld_rules.identity at
                       (Printf.sprintf
                          "The Organization %S has another name, url or logo here than on %s." id
                          page0)
                       ~fix:
                         "Describe it the same way on every page, best once in lfm-root.json's \
                          jsonld.")
                else
                  Hashtbl.replace described id
                    (List.map2 (fun a b -> if a = "" then b else a) f0 fields, page0, file0))
        s.identities)
    summaries;
  List.rev !out

(* ── Tests ── *)

let%fixture site pages =
  let parsed =
    List.map
      (fun (file, s) ->
        match
          Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ]
        with
        | Ok [ ((), Ok d) ] -> Page.v ~url:("https://x.dev/" ^ file) ~file ~bytes:s d.nodes
        | _ -> failwith "parse")
      pages
  in
  check (List.map (fun p -> summarize (snd (Engine.run_ctx (Engine.plan []) p))) parsed)
  |> List.map (fun (d : Diagnostic.t) -> (Rule_id.to_string d.rule, d.message))

let%fixture head ?(robots = "") ?(ld = "") title desc canon =
  Printf.sprintf
    {|<html><head><title>%s</title><meta name="description" content="%s"><link rel="canonical" href="%s">%s%s</head><body><p>x</p></body></html>|}
    title desc canon
    (if robots = "" then "" else Printf.sprintf {|<meta name="robots" content="%s">|} robots)
    (if ld = "" then "" else {|<script type="application/ld+json">|} ^ ld ^ "</script>")

let%test "duplicates among indexable pages, with the first page named" =
  let l =
    site
      [
        ("a/page.html", head "Bread" "About bread." "https://x.dev/a/");
        ("b/page.html", head "Bread" "About cake." "https://x.dev/b/");
        ("c/page.html", head "Cake" "About cake." "https://x.dev/a/");
        ("d/page.html", head ~robots:"noindex" "Bread" "About bread." "https://x.dev/d/");
        ("404.html", head "Bread" "x" "https://x.dev/404");
      ]
  in
  List.length l = 3
  && List.mem ("seo.duplicates", "This page has the same title as /a/page.html: \"Bread\".") l
  && List.exists (fun (_, m) -> Text.contains m "same description as /b/page.html") l
  && List.exists (fun (_, m) -> Text.contains m "same canonical URL as /a/page.html") l

let%test "one Organization and WebSite across pages" =
  let org name id =
    Printf.sprintf
      {|{"@context":"https://schema.org","@graph":[{"@type":"Organization","@id":"%s","name":"%s"},{"@type":"WebSite","@id":"https://x.dev/#site"}]}|}
      id name
  in
  let l =
    site
      [
        ("a/page.html", head ~ld:(org "Acme" "https://x.dev/#org") "A" "a" "https://x.dev/a/");
        ("b/page.html", head ~ld:(org "Acme Inc" "https://x.dev/#org") "B" "b" "https://x.dev/b/");
        ("c/page.html", head ~ld:(org "Acme" "https://x.dev/#company") "C" "c" "https://x.dev/c/");
      ]
  in
  List.exists
    (fun (r, m) ->
      r = "jsonld.identity" && Text.contains m "another name, url or logo here than on /a/page.html")
    l
  && List.exists
       (fun (r, m) ->
         r = "jsonld.graph" && Text.contains m "@id \"https://x.dev/#company\" differs")
       l

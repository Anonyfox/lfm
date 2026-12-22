open Lfm_base
module H = Lfm_html.Html
module Url = Lfm_site.Url

type page = { path : string; file : string; html : H.node list }

let rec iter_el f = function
  | H.Element { name; attrs; children; _ } ->
      f name attrs;
      List.iter (iter_el f) children
  | H.Verbatim (_, children) -> List.iter (iter_el f) children
  | _ -> ()

let attr = H.Attr.get

let ids html =
  let t = Hashtbl.create 16 in
  List.iter
    (iter_el (fun _ attrs ->
         match attr attrs "id" with Some v -> Hashtbl.replace t v () | None -> ()))
    html;
  t

let hrefs html =
  let acc = ref [] in
  List.iter
    (iter_el (fun name attrs ->
         if name = "a" || name = "area" then
           match attr attrs "href" with Some v -> acc := v :: !acc | None -> ()))
    html;
  List.rev !acc

let split_fragment u =
  let u, frag =
    match String.index_opt u '#' with
    | Some i -> (String.sub u 0 i, Some (String.sub u (i + 1) (String.length u - i - 1)))
    | None -> (u, None)
  in
  let u = match String.index_opt u '?' with Some i -> String.sub u 0 i | None -> u in
  (u, frag)

let scheme u =
  match String.index_opt u ':' with
  | Some i
    when i > 0
         && String.for_all
              (function
                | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '+' | '-' | '.' -> true | _ -> false)
              (String.sub u 0 i) ->
      Some (String.lowercase_ascii (String.sub u 0 i))
  | _ -> None

(* Resolve a relative reference against a page path: "../pricing/" from "/blog/a/". *)
let resolve ~from rel =
  let base = String.split_on_char '/' from |> List.filter (( <> ) "") in
  let base =
    if String.length from > 0 && from.[String.length from - 1] = '/' then base
    else match List.rev base with _ :: r -> List.rev r | [] -> []
  in
  let parts = String.split_on_char '/' rel in
  let trailing = String.length rel > 0 && rel.[String.length rel - 1] = '/' in
  let stack =
    List.fold_left
      (fun st p ->
        match p with
        | "" | "." -> st
        | ".." -> ( match st with _ :: r -> r | [] -> [])
        | x -> x :: st)
      (List.rev base) parts
  in
  let p = "/" ^ String.concat "/" (List.rev stack) in
  if trailing && p <> "/" then p ^ "/" else p

let finding rule file message fix = Rule.at rule file message ~fix

(* URLs typed into visible copy: http(s) URLs in text, with the line of the element that holds
   them. Code, preformatted text, scripts, styles and templates are not copy. Punctuation that ends
   a sentence is not part of the URL. *)
let visible_urls html =
  let out = ref [] in
  let skip =
    [ "code"; "pre"; "kbd"; "samp"; "script"; "style"; "template"; "noscript"; "textarea" ]
  in
  let scan line text =
    let text = H.unescape text in
    let n = String.length text in
    let rec from i =
      match Text.find ~from:i text "http" with
      | None -> ()
      | Some k ->
          let rest = String.sub text k (min 8 (n - k)) in
          if String.starts_with ~prefix:"https://" rest || String.starts_with ~prefix:"http://" rest
          then begin
            let e = ref k in
            while !e < n && not (List.mem text.[!e] [ ' '; '\t'; '\n'; '\r'; '<'; '>'; '"' ]) do
              incr e
            done;
            let rec trim e =
              if e > k && String.contains ".,;:!?)]'" text.[e - 1] then trim (e - 1) else e
            in
            let e' = trim !e in
            out := (String.sub text k (e' - k), line) :: !out;
            from !e
          end
          else from (k + 4)
    in
    from 0
  in
  let rec walk line = function
    | H.Text t -> scan line t
    | H.Element { name; children; at; _ } when not (Strings.mem name skip) ->
        List.iter (walk at.line) children
    | H.Origin (_, kids) | H.Verbatim (_, kids) -> List.iter (walk line) kids
    | _ -> ()
  in
  List.iter (walk 0) html;
  List.rev !out

let summaries = Stage.create ()

let summary p =
  Stage.get summaries p.file (p.path, p.html) (fun () ->
      (ids p.html, hrefs p.html, visible_urls p.html))

let check ?(par = Lfm_par.sequential) ?base ?(unread = []) ?(free = fun _ -> false)
    ?(mounted = fun _ -> None) ~slash ~declared pages =
  (* Page paths are where pages are served (Model.served): under the base URL's path, if it has one.
     A root path outside it belongs to another site on the same host. *)
  let origin = Option.fold ~none:"" ~some:Url.origin base and prefix = Url.path base in
  let inside href =
    prefix = ""
    || String.starts_with ~prefix:(prefix ^ "/") href
    || href = prefix
    || String.starts_with ~prefix:(prefix ^ "#") href
    || String.starts_with ~prefix:(prefix ^ "?") href
  in
  (* Every page with its ids, computed once in parallel; read-only while the pages are checked. *)
  let by_path = Hashtbl.create (List.length pages) in
  let links = Lfm_par.map par summary pages in
  List.iter2 (fun p (ids, _, _) -> Hashtbl.replace by_path p.path (p, ids)) pages links;
  (* Pages that exist but did not render: their own error says why, so links to them are fine and
     only their fragments cannot be checked. *)
  let unread_paths = Hashtbl.create 8 in
  List.iter (fun u -> Hashtbl.replace unread_paths u ()) unread;
  let exists path = Hashtbl.mem by_path path || Hashtbl.mem unread_paths path in
  (* Built before the parallel checks: a lazy value must not be forced from several domains. *)
  let all_paths = Hashtbl.fold (fun k _ acc -> k :: acc) by_path unread in
  let other_form u =
    if u = "/" then u
    else if String.length u > 1 && u.[String.length u - 1] = '/' then
      String.sub u 0 (String.length u - 1)
    else u ^ "/"
  in
  (* Each page's links are checked in parallel into its own findings and targets, merged after. *)
  let per_page =
    Lfm_par.map par
      (fun (p, (_, hrefs, _)) ->
        let linked = ref [] and findings = ref [] in
        let add ?other d =
          Option.iter (fun p -> Stage.relate d [ p ]) other;
          findings := d :: !findings
        in
        let mark path = linked := path :: !linked in
        List.iter
          (fun href ->
            let err = finding in
            let target_fragment (target, target_ids) frag =
              match frag with
              (* Browsers try the fragment as written, then percent-decoded: #caf%C3%A9 finds
                 id="café". *)
              | Some f when f <> "" && not (Lfm_check.Ids.finds target_ids f) ->
                  add ~other:target.path
                    (err Compile_rules.links_fragments p.file
                       (Printf.sprintf "%s links to #%s, but %s has no element with id=\"%s\"."
                          p.path f target.path f)
                       (Printf.sprintf
                          "Add id=\"%s\" to the target element on %s, or fix the fragment." f
                          target.path))
              | _ -> ()
            in
            (* A link to the site's own origin is a root path, checked like one. *)
            let href =
              let b = String.length origin in
              if
                b > 0
                && String.length href > b
                && String.starts_with ~prefix:origin href
                && (href.[b] = '/' || href.[b] = '#' || href.[b] = '?')
              then String.sub href b (String.length href - b)
              else if b > 0 && href = origin then "/"
              else href
            in
            match scheme href with
            | Some ("http" | "https") ->
                if not (declared href) then
                  add
                    (err Compile_rules.links_declared p.file
                       (Printf.sprintf "The external link %s is not in the config." href)
                       "Put the URL in lfm.json (or lfm-root.json) and print it from there: an \
                        invented URL cannot ship.")
            | Some _ -> ()
            | None when String.starts_with ~prefix:"//" href ->
                add
                  (err Compile_rules.links_syntax p.file
                     (Printf.sprintf "%s is protocol-relative." href)
                     "Write the full https:// URL and put it in the config.")
            | None when href = "" ->
                add
                  (err Compile_rules.links_syntax p.file "An empty href."
                     "Give the link its target.")
            | None when href.[0] = '#' ->
                Option.iter
                  (fun self ->
                    target_fragment self (Some (String.sub href 1 (String.length href - 1))))
                  (Hashtbl.find_opt by_path p.path)
            | None when href.[0] = '/' && not (inside href) ->
                (* Another site on the same host: as external as any other. *)
                let url = origin ^ href in
                if not (declared url) then
                  add
                    (err Compile_rules.links_declared p.file
                       (Printf.sprintf "%s is outside this site, which is served under %s/." href
                          prefix)
                       (Printf.sprintf
                          "Put %s in lfm.json (or lfm-root.json) and print it from there, or link \
                           a page of this site."
                          url))
            | None when href.[0] = '/' -> (
                let path, frag = split_fragment href in
                match Hashtbl.find_opt by_path path with
                | Some ((target, _) as t) ->
                    (* A page's links to itself do not keep it from being an orphan. *)
                    if target.path <> p.path then mark target.path;
                    target_fragment t frag
                | None when Hashtbl.mem unread_paths path -> if path <> p.path then mark path
                | None when mounted path = Some true -> ()
                | None when mounted path = Some false ->
                    add
                      (err Compile_rules.links_unknown p.file
                         (Printf.sprintf "%s is under a mount, and its folder has no file there."
                            path)
                         "Link to a file the mounted folder holds, or build that folder first.")
                | None ->
                    if exists (other_form path) then
                      add ~other:(other_form path)
                        (err Compile_rules.links_form p.file
                           (Printf.sprintf "%s is written in the wrong form for this site." path)
                           (Printf.sprintf "Write %s%s (trailingSlash is %b)." (other_form path)
                              (match frag with Some f -> "#" ^ f | None -> "")
                              slash))
                    else if not (String.contains (Filename.basename path) '.') then
                      let paths = all_paths in
                      add ~other:path
                        (err Compile_rules.links_unknown p.file
                           (Printf.sprintf "%s is not a page of this site." path)
                           (match Fuzzy.closest ~max:3 path paths with
                           | Some q -> Printf.sprintf "Did you mean %s?" q
                           | None ->
                               "Link to an existing page, or create it with lfm init. If something \
                                else serves it on this host, name the path under mounts in \
                                lfm-root.json.")))
            | None -> (
                (* ./ and ../ are files; one that lands on a page is the wrong kind of link. *)
                let path, _ = split_fragment href in
                let target = resolve ~from:p.path path in
                match
                  (Hashtbl.find_opt by_path target, Hashtbl.find_opt by_path (other_form target))
                with
                | Some (t, _), _ | None, Some (t, _) ->
                    add ~other:t.path
                      (err Compile_rules.links_relative p.file
                         (Printf.sprintf "%s is a relative link to the page %s." href t.path)
                         (Printf.sprintf "Write the root path: %s." t.path))
                | None, None -> ()))
          hrefs;
        (List.rev !findings, !linked))
      (List.combine pages links)
  in
  let linked = Hashtbl.create 64 and seen = Hashtbl.create 64 and findings = ref [] in
  let add d =
    if not (Hashtbl.mem seen d) then (
      Hashtbl.replace seen d ();
      findings := d :: !findings)
  in
  List.iter
    (fun (fs, ls) ->
      List.iter add fs;
      List.iter (fun l -> Hashtbl.replace linked l ()) ls)
    per_page;
  (* URLs typed into the copy: one the config does not declare is as invented as a link to it. *)
  List.iter2
    (fun p (_, _, visible) ->
      List.iter
        (fun (url, line) ->
          if not (declared url) then
            add
              (Rule.at Compile_rules.links_declared p.file ~line
                 (Printf.sprintf "The URL %s is typed into the copy and not in the config." url)
                 ~fix:
                   "Put the URL in lfm.json (or lfm-root.json) and print it from there, as a link \
                    where visitors should follow it."))
        visible)
    pages links;
  (* Orphans: pages no other page links to; the home page is exempt. *)
  if List.length pages > 1 then
    List.iter
      (fun p ->
        if p.path <> "/" && not (Hashtbl.mem linked p.path) then
          add
            (if free p.path then
               finding Compile_rules.links_orphan p.file
                 (Printf.sprintf "No page links to the free download %s." p.path)
                 "Link to it from the page where it earns the reader's trust, such as beside the \
                  evidence it holds; nobody finds a freebie no page names."
             else
               finding Compile_rules.links_orphan p.file
                 (Printf.sprintf "No page links to %s." p.path)
                 "Link to it from a listing or the navigation, or remove the page."))
      pages;
  List.rev !findings

let noindex html =
  let found = ref false in
  List.iter
    (iter_el (fun name attrs ->
         if name = "meta" && attr attrs "name" = Some "robots" then
           match attr attrs "content" with
           | Some c
             when String.length c >= 7
                  &&
                  let lc = String.lowercase_ascii c in
                  let rec has i =
                    i + 7 <= String.length lc && (String.sub lc i 7 = "noindex" || has (i + 1))
                  in
                  has 0 ->
               found := true
           | _ -> ()))
    html;
  !found

let indexing = Stage.create ()

let sitemap ?(lastmod = fun _ -> None) ?(mounted = []) ~base pages =
  if base = None then None
  else
    let b = Buffer.create 4096 in
    Buffer.add_string b
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
       <urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n";
    List.iter
      (fun p ->
        if not (Stage.get indexing p.file p.html (fun () -> noindex p.html)) then
          Buffer.add_string b
            ("  <url><loc>"
            ^ H.escape_text (Url.absolute base p.path)
            ^
            match lastmod p.path with
            | Some day -> "</loc><lastmod>" ^ day ^ "</lastmod></url>\n"
            | None -> "</loc></url>\n"))
      (List.sort (fun a b -> compare a.path b.path) pages);
    List.iter
      (fun path ->
        Buffer.add_string b
          ("  <url><loc>" ^ H.escape_text (Url.absolute base path) ^ "</loc></url>\n"))
      (List.sort compare mounted);
    Buffer.add_string b "</urlset>\n";
    Some (Buffer.contents b)

let robots ?(sitemaps = []) ~base () =
  (* Only a site at its host's root owns robots.txt (sweep D). *)
  if Url.at_host_root base then
    Some
      (String.concat ""
         (("User-agent: *\nAllow: /\n\nSitemap: " ^ Url.absolute base "/sitemap.xml\n")
         :: List.map
              (fun s ->
                "Sitemap: "
                ^ (if String.starts_with ~prefix:"https://" s then s else Url.absolute base s)
                ^ "\n")
              sitemaps))
  else None

(* ── Tests ── *)

let%fixture el name attrs children =
  H.el ~attrs:(List.map (fun (k, v) -> (k, Some v)) attrs) name children

let%fixture a href = el "a" [ ("href", href) ] []
let%fixture pg path html = { path; file = "s" ^ path ^ "page.html"; html }

let%fixture site () =
  [
    pg "/" [ a "/pricing/"; a "/blog/a/#results"; a "https://github.com/x" ];
    pg "/pricing/" [ el "h2" [ ("id", "faq") ] []; a "/"; a "#faq" ];
    pg "/blog/a/"
      [
        el "section" [ ("id", "results") ] [];
        a "../../pricing/";
        a "/pricing";
        a "/pricing/#plans";
        a "/prizing/";
        a "http://evil.example/";
      ];
  ]

let%fixture msgs () =
  List.map
    (fun (d : Diagnostic.t) -> (Rule_id.to_string d.rule, d.fix))
    (check ~slash:true ~declared:(fun s -> Strings.mem s [ "https://github.com/x" ]) (site ()))

let%test "every kind of broken link, each with its fix" =
  let msgs = msgs () in
  msgs
  = [
      ("links.relative", "Write the root path: /pricing/.");
      ("links.form", "Write /pricing/ (trailingSlash is true).");
      ( "links.fragments",
        "Add id=\"plans\" to the target element on /pricing/, or fix the fragment." );
      ("links.unknown", "Did you mean /pricing/?");
      ( "links.declared",
        "Put the URL in lfm.json (or lfm-root.json) and print it from there: an invented URL \
         cannot ship." );
    ]

let%test "links to the site's own origin are internal" =
  check ?base:(Url.base "https://x.dev") ~slash:true
    ~declared:(fun s -> Strings.mem s [])
    [ pg "/" [ a "https://x.dev/p/"; a "https://x.dev/q/" ]; pg "/p/" [ a "https://x.dev" ] ]
  |> List.map (fun (d : Diagnostic.t) -> d.message)
  = [ "/q/ is not a page of this site." ]

let%test "orphans are warned, the home page is exempt" =
  let ds =
    check ~slash:true
      ~declared:(fun s -> Strings.mem s [])
      [ pg "/" []; pg "/lonely/" [ a "/lonely/#top"; el "p" [ ("id", "top") ] [] ] ]
  in
  List.map (fun (d : Diagnostic.t) -> d.message) ds = [ "No page links to /lonely/." ]

let%test "a page that did not render is still a page: links to it are fine, its fragments unchecked"
    =
  check ~slash:true ~unread:[ "/broken/" ]
    ~declared:(fun _ -> false)
    [ pg "/" [ a "/broken/"; a "/broken/#top"; a "/broken"; a "/brokne/" ] ]
  |> List.map (fun (d : Diagnostic.t) -> (Rule_id.to_string d.rule, d.message))
  = [
      ("links.form", "/broken is written in the wrong form for this site.");
      ("links.unknown", "/brokne/ is not a page of this site.");
    ]

let%test "relative resolution" =
  resolve ~from:"/blog/a/" "../../pricing/" = "/pricing/"
  && resolve ~from:"/blog/a" "b" = "/blog/b"
  && resolve ~from:"/" "./x/" = "/x/"

let%test
    "sitemap leaves out noindex pages and dates the pages that have a day; robots only at the \
     host's root" =
  let s =
    sitemap ~base:(Url.base "https://x.dev")
      [
        pg "/" [];
        pg "/hidden/"
          [ H.el ~attrs:[ ("name", Some "robots"); ("content", Some "noindex, follow") ] "meta" [] ];
      ]
  in
  s
  = Some
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
       <urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n\
      \  <url><loc>https://x.dev/</loc></url>\n\
       </urlset>\n"
  && sitemap
       ~lastmod:(fun p -> if p = "/" then Some "2026-12-01" else None)
       ~base:(Url.base "https://x.dev")
       [ pg "/" []; pg "/b/" [] ]
     = Some
         "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
          <urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n\
         \  <url><loc>https://x.dev/</loc><lastmod>2026-12-01</lastmod></url>\n\
         \  <url><loc>https://x.dev/b/</loc></url>\n\
          </urlset>\n"
  && robots ~base:(Url.base "https://x.dev") () <> None
  && robots ~base:(Url.base "https://x.dev/docs") () = None
  && sitemap ~base:None [] = None

let%test "under a base path: page paths carry it, other paths on the host are external" =
  check ?base:(Url.base "https://x.dev/docs") ~slash:true
    ~declared:(fun s -> s = "https://x.dev/shop/")
    [
      pg "/docs/" [ a "/docs/p/"; a "https://x.dev/docs/p/#top"; a "/shop/"; a "/blog/"; a "/docs" ];
      pg "/docs/p/" [ el "i" [ ("id", "top") ] []; a "/docs/"; a "/docs/q/" ];
    ]
  |> List.map (fun (d : Diagnostic.t) -> d.message)
  = [
      "/blog/ is outside this site, which is served under /docs/.";
      "/docs is written in the wrong form for this site.";
      "/docs/q/ is not a page of this site.";
    ]
  && sitemap ~base:(Url.base "https://x.dev/docs") [ pg "/docs/p/" [] ]
     = Some
         "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
          <urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n\
         \  <url><loc>https://x.dev/docs/p/</loc></url>\n\
          </urlset>\n"

let%test "a percent-encoded fragment finds its id" =
  check ~slash:true
    ~declared:(fun _ -> false)
    [
      pg "/" [ a "/p/#caf%C3%A9"; a "/p/#caf%C3%A8" ];
      pg "/p/" [ el "h2" [ ("id", "caf\xc3\xa9") ] []; a "/" ];
    ]
  |> List.map (fun (d : Diagnostic.t) -> d.message)
  = [ "/ links to #caf%C3%A8, but /p/ has no element with id=\"caf%C3%A8\"." ]

let%test "a URL typed into the copy is checked like a link; code is not copy" =
  let page =
    pg "/"
      [
        el "p" [] [ H.source_text "Visit https://example.org/a, or https://github.com/x." ];
        el "code" [] [ H.source_text "https://code.example/" ];
      ]
  in
  match check ~slash:true ~declared:(fun s -> s = "https://github.com/x") [ page ] with
  | [ d ] ->
      Text.contains d.message "https://example.org/a" && Rule_id.to_string d.rule = "links.declared"
  | _ -> false

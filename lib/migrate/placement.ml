open Lfm_base

type page = { old_dir : string; new_dir : string; path : string }

type project = {
  dir : string;  (** Relative. *)
  file : string;  (** Its lfm.json, absolute. *)
  cfg : Config.page;
  url : Href.t option;
  templates : (string * string) list;
      (** The templates in partials/: what Go lfm parsed beside the page's own. *)
  source : string;  (** index.html.tmpl *)
}

let ( / ) = Filename.concat
let rel_join a b = if a = "" then b else if b = "" then a else a ^ "/" ^ b
let inside ~dir path = dir = "" || String.starts_with ~prefix:(dir ^ "/") path

let origin (u : Href.t) =
  u.scheme ^ "://" ^ Href.host_string u
  ^ match u.port with Some p -> ":" ^ string_of_int p | None -> ""

let segments path = List.filter (( <> ) "") (String.split_on_char '/' path)
let rec common a b = match (a, b) with x :: a', y :: b' when x = y -> x :: common a' b' | _ -> []
let diag rule (file : string) message fix = Rule.report rule ~at:(Diagnostic.file file) message ~fix

type t = {
  site : bool;
  origin_ : string;
  base_url : string;
  site_dir : string;
  placed : (project * page) list;
}

let destination ~root ~entries ~site projects findings =
  (* Where the site goes: the deepest folder holding every project, when it holds nothing but
       them and the folders on the way (a site's folders hold only pages); else a folder of its own
       beside what is not lfm's. *)
  if not site then ""
  else
    let dirs = List.map (fun p -> segments p.dir) projects in
    let c = match dirs with [] -> [] | d :: rest -> List.fold_left common d rest in
    let c = String.concat "/" c in
    let pure =
      let rec ok rel =
        List.for_all
          (fun name ->
            let r = rel_join rel name in
            if List.exists (fun p -> p.dir = r) projects then true
            else if List.exists (fun p -> inside ~dir:r p.dir) projects then ok r
            else List.mem name [ ".git"; ".gitignore"; ".DS_Store" ] && rel = "")
          (entries rel)
      in
      ok c
    in
    if pure then c
    else
      match List.find_opt (fun n -> not (List.mem n (entries c))) [ "site"; "web"; "www" ] with
      | Some n -> rel_join c n
      | None ->
          findings :=
            diag Migrate_rules.collision (root / c)
              "The site needs a folder of its own here, and site/, web/ and www/ are taken."
              "Free one of them, then migrate."
            :: !findings;
          rel_join c "site"

let check_targets ~root placed ~site findings =
  (* Two projects with one URL; a folder that is taken. *)
  let by_dir = Hashtbl.create 32 in
  List.iter
    (fun (p, pg) ->
      match Hashtbl.find_opt by_dir pg.new_dir with
      | Some (q : project) ->
          findings :=
            diag Migrate_rules.duplicate p.file
              (Printf.sprintf "%s and %s both declare the URL %s." (rel_join q.dir "lfm.json")
                 (rel_join p.dir "lfm.json") pg.path)
              "Delete the stale project or correct its url."
            :: !findings
      | None -> Hashtbl.replace by_dir pg.new_dir p)
    placed;
  if site then
    List.iter
      (fun (p, pg) ->
        let target = root / pg.new_dir in
        let ours =
          pg.new_dir = p.dir
          || List.exists
               (fun (q, _) -> inside ~dir:pg.new_dir q.dir || inside ~dir:q.dir pg.new_dir)
               placed
        in
        if Sys.file_exists target && not ours then
          findings :=
            diag Migrate_rules.collision target
              (Printf.sprintf "The page %s goes to %s/, which holds other files." pg.path pg.new_dir)
              (Printf.sprintf "Move %s/ away, then migrate." pg.new_dir)
            :: !findings)
      placed

let place ~root ~entries projects findings =
  (* One host is one site. *)
  let hosts =
    List.sort_uniq compare (List.filter_map (fun p -> Option.map origin p.url) projects)
  in
  if List.length hosts > 1 then
    findings :=
      diag Migrate_rules.duplicate root
        (Printf.sprintf "The projects here serve %d hosts; one host is one site. %s."
           (List.length hosts)
           (String.concat "; "
              (List.map
                 (fun h ->
                   let dirs =
                     List.filter_map
                       (fun p ->
                         if Option.map origin p.url = Some h then Some (p.dir ^ "/") else None)
                       projects
                   in
                   Printf.sprintf "%s: %s" h (String.concat ", " dirs))
                 hosts)))
        "Move each host's projects into a folder of their own (git mv), commit, then run lfm \
         migrate in each folder."
      :: !findings;
  List.iter
    (fun p ->
      if p.url = None then
        findings :=
          diag Migrate_rules.config p.file "The project has no url, so its page has no place."
            "Set url in the Go lfm.json."
          :: !findings)
    projects;
  let site = List.length projects > 1 in
  let origin_ = match hosts with [ h ] -> h | _ -> "" in
  let base_segments =
    match
      List.filter_map (fun p -> Option.map (fun (u : Href.t) -> segments u.path) p.url) projects
    with
    | [] -> []
    | [ only ] -> only
    | first :: rest -> List.fold_left common first rest
  in
  let base_url =
    origin_ ^ "/" ^ String.concat "/" base_segments ^ if base_segments = [] then "" else "/"
  in
  let site_dir = destination ~root ~entries ~site projects findings in
  let own_segments (u : Href.t) =
    List.filteri (fun i _ -> i >= List.length base_segments) (segments u.path)
  in
  (* A page with pages below its URL is a hub: it is the index/ of its group, as / is the
       site's. *)
  let all_own = List.filter_map (fun p -> Option.map own_segments p.url) projects in
  let is_prefix a b =
    List.length a < List.length b && List.filteri (fun i _ -> i < List.length a) b = a
  in
  let placed =
    List.filter_map
      (fun p ->
        match p.url with
        | None -> None
        | Some u ->
            let segs = segments u.path in
            let own = own_segments u in
            let hub = List.exists (is_prefix own) all_own in
            let new_dir =
              if not site then p.dir
              else
                rel_join site_dir
                  (String.concat "/" (if hub || own = [] then own @ [ "index" ] else own))
            in
            let unplaceable = site && not (List.for_all Lfm_site.Discover.is_slug own) in
            if site then
              List.iter
                (fun s ->
                  if not (Lfm_site.Discover.is_slug s) then
                    findings :=
                      diag Migrate_rules.config p.file
                        (Printf.sprintf
                           "The URL segment %s is not a folder name lfm reads, so the page has no \
                            folder for its url."
                           s)
                        (Printf.sprintf "Use %s in the url." (Lfm_site.Discover.slugify s))
                      :: !findings)
                own;
            (* Reported; the other pages are placed and proven without it. *)
            if unplaceable then None
            else
              Some
                ( p,
                  {
                    old_dir = p.dir;
                    new_dir;
                    path = ("/" ^ String.concat "/" segs ^ if segs = [] then "" else "/");
                  } ))
      projects
  in
  check_targets ~root placed ~site findings;
  { site; origin_; base_url; site_dir; placed }

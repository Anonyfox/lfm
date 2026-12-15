(* lfm migrate's plan: Go projects found and read, placed by their URLs, translated, their components
   shared across pages, their config split into a site's root and its pages, and every file the
   result writes, moves, removes and keeps. Pure but for reading the disk. *)
open Lfm_base
module J = Json
module T = Translate

type page = { old_dir : string; new_dir : string; path : string }

type t = {
  root : string;
  site : bool;
  site_dir : string;
  pages : page list;
  components : (string * string list) list;
  writes : (string * string) list;
  moves : (string * string) list;
  stays : string list;
  slash : bool;
  removes : string list;
  kept : string list;
  dropped : string list;
  findings : Diagnostic.t list;
  prune : string list;
}

let errors t =
  List.length (List.filter (fun (d : Diagnostic.t) -> d.severity = Severity.Error) t.findings)

let ( / ) = Filename.concat
let rel_join a b = if a = "" then b else if b = "" then a else a ^ "/" ^ b

(* ── Finding the Go projects ── *)

(* Where Go lfm skills install put its copies. *)
let skill_dirs = [ ".claude/skills"; ".agents/skills" ]

let skipped_dirs =
  [ ".git"; "node_modules"; "output"; "distribution"; ".lfm"; "_output"; "_distribution" ]

let is_go_project dir =
  Sys.file_exists (dir / "lfm.json") && Sys.file_exists (dir / "index.html.tmpl")

(* [d] is carried by [p]: equal, an object whose every key [p] carries, a list whose every item
   [p] holds. *)
let rec covers (d : J.t) (p : J.t) =
  d = p
  ||
  match (d, p) with
  | `Assoc dl, `Assoc pl ->
      List.for_all
        (fun (k, v) -> match List.assoc_opt k pl with Some pv -> covers v pv | None -> false)
        dl
  | `List dl, `List pl -> List.for_all (fun x -> List.exists (covers x) pl) dl
  | _ -> false

(* Go lfm's config without a page: defaults a project's own script copied into its pages. *)
let go_config dir =
  match Option.map J.of_string (Fs.read (dir / "lfm.json")) with
  | Some (Ok (`Assoc l)) when List.mem_assoc "schemaVersion" l -> Some l
  | _ -> None

(* Folders that never hold a page: hidden ones, build output, vendored code and test fixtures, whose
   copies of pages would claim their URLs. *)
let not_pages name =
  name.[0] = '.'
  || List.mem name skipped_dirs
  || List.mem name [ "target"; "vendor"; "testdata"; "fixtures"; "__fixtures__" ]

(* One walk for discovery, template inputs and moves. A directory link is
   an entry to keep or move, never a second project or a route outside the
   migration root. A project may own files under a non-page folder. *)
type inventory = {
  folders : string list;
  projects : string list;
  readable : string -> bool;
  entries : string -> string list;
  files : string -> string list;
}

let inventory root =
  let listings = Hashtbl.create 32 and owners = Hashtbl.create 32 in
  let searchable = Hashtbl.create 32 in
  let parent rel = match Filename.dirname rel with "." -> "" | dir -> dir in
  let enter rel =
    let dir = parent rel and name = Filename.basename rel in
    (Hashtbl.mem searchable dir && not (not_pages name))
    ||
    match Hashtbl.find_opt owners dir with
    | Some project -> dir <> project || not (List.mem name skipped_dirs)
    | None -> false
  in
  let visit path entries =
    let rel = if path = root then "" else Fs.relative ~base:root path in
    let names =
      List.map (fun (e : Fs.entry) -> e.name) (Option.value ~default:[] entries)
      |> List.sort compare
    in
    if Option.is_some entries then Hashtbl.add listings rel names;
    let page_folder =
      rel = "" || (Hashtbl.mem searchable (parent rel) && not (not_pages (Filename.basename rel)))
    in
    let project =
      page_folder && List.mem "lfm.json" names && List.mem "index.html.tmpl" names
      && is_go_project path
    in
    if page_folder then Hashtbl.add searchable rel project;
    match Hashtbl.find_opt owners (parent rel) with
    | Some project -> Hashtbl.add owners rel project
    | None -> if project then Hashtbl.add owners rel rel
  in
  let by_project = Hashtbl.create 16 in
  let lookup table key = Option.value ~default:[] (Hashtbl.find_opt table key) in
  Fs.walk ~visit ~enter root
  |> List.iter (fun (rel, (e : Fs.entry)) ->
      if e.kind <> Fs.Dir then
        Option.iter
          (fun project ->
            let file = if project = "" then rel else Fs.relative ~base:project rel in
            Hashtbl.replace by_project project (file :: lookup by_project project))
          (Hashtbl.find_opt owners (parent rel)));
  (* Reproduce sorted depth-first directory order, including a/child before a-b.
     Files already arrive in relative path order from Fs.walk. *)
  let folders =
    List.of_seq (Hashtbl.to_seq_keys searchable)
    |> List.map (fun path -> (String.split_on_char '/' path, path))
    |> List.sort compare |> List.map snd
  in
  {
    folders;
    projects = List.filter (Hashtbl.find searchable) folders;
    readable = Hashtbl.mem listings;
    entries = lookup listings;
    files = (fun dir -> List.rev (lookup by_project dir));
  }

let inside ~dir path = dir = "" || String.starts_with ~prefix:(dir ^ "/") path

(* ── Reading a project ── *)

type project = {
  dir : string;  (** Relative. *)
  file : string;  (** Its lfm.json, absolute. *)
  cfg : Config.page;
  url : Href.t option;
  templates : (string * string) list;
      (** The templates in partials/: what Go lfm parsed beside the page's own. *)
  source : string;  (** index.html.tmpl *)
}

let read_project tree root dir findings =
  let abs = root / dir in
  let file = abs / "lfm.json" in
  match Json_src.parse ~file (Option.value ~default:"" (Fs.read file)) with
  | Error ds ->
      findings := ds @ !findings;
      None
  | Ok json ->
      (* Both folders go away after translation. Never treat a link or an
         unreadable input folder as empty and discard its contents. *)
      List.iter
        (fun name ->
          let rel = rel_join dir name in
          if List.mem name (tree.entries dir) && not (tree.readable rel) then
            findings :=
              Rule.report Migrate_rules.config
                ~at:(Diagnostic.file (root / rel))
                "The migration needs a readable local folder here."
                ~fix:"Replace the link or file with the folder contents and check its permissions."
              :: !findings)
        [ "data"; "partials" ];
      let data =
        let d = abs / "data" in
        List.filter_map
          (fun name ->
            if Filename.check_suffix name ".json" then (
              let f = d / name in
              match Json_src.parse ~file:f (Option.value ~default:"" (Fs.read f)) with
              | Ok j -> Some (f, j)
              | Error ds ->
                  findings := ds @ !findings;
                  None)
            else None)
          (tree.entries (rel_join dir "data"))
      in
      let cfg = Config.page ~file json ~data in
      findings := cfg.findings @ !findings;
      let url =
        match cfg.config with
        | `Assoc l -> (
            match List.assoc_opt "url" l with
            | Some (`String u) -> Result.to_option (Href.parse u)
            | _ -> None)
        | _ -> None
      in
      let templates =
        (* What Go lfm parsed beside the page's template: its partials/ folder, nothing else. *)
        tree.files dir
        |> List.filter_map (Text.drop_prefix ~prefix:"partials/")
        |> List.filter (fun r -> Filename.check_suffix r ".tmpl")
        |> List.map (fun r ->
            (abs / "partials" / r, Option.value ~default:"" (Fs.read (abs / "partials" / r))))
      in
      Some
        {
          dir;
          file;
          cfg;
          url;
          templates;
          source = Option.value ~default:"" (Fs.read (abs / "index.html.tmpl"));
        }

(* ── Paths ── *)

let origin (u : Href.t) =
  u.scheme ^ "://" ^ Href.host_string u
  ^ match u.port with Some p -> ":" ^ string_of_int p | None -> ""

let segments path = List.filter (( <> ) "") (String.split_on_char '/' path)
let rec common a b = match (a, b) with x :: a', y :: b' when x = y -> x :: common a' b' | _ -> []

(* A URL on the site, as a path from its origin; another URL as it is. *)
let site_href ~origin_ (u : string) =
  if String.starts_with ~prefix:origin_ u then
    let rest = String.sub u (String.length origin_) (String.length u - String.length origin_) in
    if rest = "" then "/" else if rest.[0] = '/' then rest else u
  else u

(* ── Components' files ── *)

(* Relative references in markup: src, href, srcset, poster, url(). Static ones, and whether any is
   computed. *)
let references html =
  let found = ref [] and computed = ref false in
  (* Links are checked by the link rules; media names files. *)
  let consider ~media v =
    let v = String.trim v in
    if v = "" || v.[0] = '#' || v.[0] = '/' || String.contains v ':' || Text.contains v "{%" then ()
    else if Text.contains v "{{" then (if media then computed := true)
    else
      found :=
        (match String.index_opt v '?' with Some k -> String.sub v 0 k | None -> v) :: !found
  in
  List.iter
    (fun attr ->
      let pat = attr ^ "=\"" in
      let rec scan from =
        match Text.find ~from html pat with
        | Some k -> (
            let start = k + String.length pat in
            match String.index_from_opt html start '"' with
            | Some e ->
                let v = String.sub html start (e - start) in
                let media = attr <> " href" in
                if attr = " srcset" then
                  List.iter
                    (fun c -> consider ~media (List.hd (String.split_on_char ' ' (String.trim c))))
                    (String.split_on_char ',' v)
                else consider ~media v;
                scan (e + 1)
            | None -> ())
        | None -> ()
      in
      scan 0)
    [ " src"; " href"; " srcset"; " poster" ];
  (List.sort_uniq compare !found, !computed)

(* ── JSON-LD: Go template strings to lfm's ── *)

let rec jsonld translate (j : J.t) : J.t =
  match j with
  | `String s when Text.contains s "{{" -> `String (translate s)
  | `List l -> `List (List.map (jsonld translate) l)
  | `Assoc l -> `Assoc (List.map (fun (k, v) -> (k, jsonld translate v)) l)
  | j -> j

let map_key k f = function
  | `Assoc l -> `Assoc (List.map (fun (k', v) -> if k' = k then (k', f v) else (k', v)) l)
  | j -> j

(* Rule levels for rules this lfm has; the rest are listed as dropped. *)
let known_rules dropped label (j : J.t) =
  map_key "rules"
    (function
      | `Assoc l ->
          `Assoc
            (List.filter
               (fun (id, _) ->
                 let known = Option.is_some (Rule.find (Rule_id.v id)) in
                 if not known then dropped := Printf.sprintf "%s (%s)" id label :: !dropped;
                 known)
               l)
      | j -> j)
    j

let json_text file (j : J.t) =
  let s = J.to_string j in
  match Json_src.canonical ~file s with Ok c -> c | Error _ -> s ^ "\n"

(* ── The plan ── *)

let diag rule (file : string) message fix = Rule.report rule ~at:(Diagnostic.file file) message ~fix

let make root =
  let root = Fs.absolute root in
  let findings = ref [] in
  let tree = inventory root in
  let go_dirs = tree.projects in
  if go_dirs = [] then
    Error
      (if Sys.file_exists (root / "page.html") || Sys.file_exists (root / "lfm-root.json") then
         `Migrated
       else `Empty)
  else begin
    (* A project inside another one is a copy, never a page. *)
    let nested, tops =
      List.partition (fun d -> List.exists (fun o -> o <> d && inside ~dir:o d) go_dirs) go_dirs
    in
    List.iter
      (fun d ->
        let outer = List.find (fun o -> o <> d && inside ~dir:o d) go_dirs in
        findings :=
          diag Migrate_rules.nested
            (root / d / "lfm.json")
            (Printf.sprintf "%s/ is a Go lfm project inside the project %s/: a copy, not a page." d
               (if outer = "" then "." else outer))
            (Printf.sprintf "Delete %s/ (git keeps it), then migrate." d)
          :: !findings)
      nested;
    let projects = List.filter_map (fun d -> read_project tree root d findings) tops in
    (* A Go lfm.json above pages, with no page of its own: defaults the pages already carry. It
       goes; a setting some page lacks is named, so nothing is lost unseen. *)
    let defaults =
      List.filter_map
        (fun d ->
          if (not (List.mem "lfm.json" (tree.entries d))) || List.mem d go_dirs then None
          else
            match go_config (root / d) with
            | Some l when List.exists (fun g -> g <> d && inside ~dir:d g) go_dirs -> Some (d, l)
            | _ -> None)
        tree.folders
    in
    List.iter
      (fun (d, l) ->
        let pages =
          List.filter_map
            (fun g -> if inside ~dir:d g && g <> d then go_config (root / g) else None)
            go_dirs
        in
        List.iter
          (fun (k, v) ->
            if
              (not (List.mem k [ "schemaVersion"; "url"; "title"; "description"; "language" ]))
              && List.exists
                   (fun p ->
                     match List.assoc_opt k p with Some pv -> not (covers v pv) | None -> true)
                   pages
            then
              findings :=
                diag Migrate_rules.config
                  (root / d / "lfm.json")
                  (Printf.sprintf
                     "%s in this Go lfm.json, which has no page, is not the same in every page \
                      below it."
                     k)
                  "Copy it into the Go pages that should have it, or remove it here, then migrate."
                :: !findings)
          l)
      defaults;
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
    (* Where each page goes. *)
    (* Where the site goes: the deepest folder holding every project, when it holds nothing but
       them and the folders on the way (a site's folders hold only pages); else a folder of its own
       beside what is not lfm's. *)
    let site_dir =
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
              (tree.entries rel)
          in
          ok c
        in
        if pure then c
        else
          match
            List.find_opt (fun n -> not (List.mem n (tree.entries c))) [ "site"; "web"; "www" ]
          with
          | Some n -> rel_join c n
          | None ->
              findings :=
                diag Migrate_rules.collision (root / c)
                  "The site needs a folder of its own here, and site/, web/ and www/ are taken."
                  "Free one of them, then migrate."
                :: !findings;
              rel_join c "site"
    in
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
                             "The URL segment %s is not a folder name lfm reads, so the page has \
                              no folder for its url."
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
                (Printf.sprintf "The page %s goes to %s/, which holds other files." pg.path
                   pg.new_dir)
                (Printf.sprintf "Move %s/ away, then migrate." pg.new_dir)
              :: !findings)
        placed;
    (* Translation. *)
    (* The site's URL style as Go's pages wrote their urls: most without a trailing slash makes
       lfm's trailingSlash false, so every link keeps its address. *)
    let slash =
      let paths =
        List.filter_map
          (fun (p : project) ->
            match p.url with Some u when u.path <> "/" && u.path <> "" -> Some u.path | _ -> None)
          projects
      in
      let without = List.filter (fun x -> not (String.ends_with ~suffix:"/" x)) paths in
      not (2 * List.length without > List.length paths)
    in
    (* A link to one of the site's pages, written in the site's form: Go's server answered both
       /portfolio and /portfolio/; lfm links each page one way. *)
    let page_paths =
      List.filter_map
        (fun (p : project) ->
          match p.url with
          | Some u ->
              let x = u.path in
              Some
                (if String.ends_with ~suffix:"/" x && x <> "/" then
                   String.sub x 0 (String.length x - 1)
                 else x)
          | None -> None)
        projects
    in
    let in_form href =
      let path, rest =
        match String.index_from_opt href 0 '#' with
        | Some k -> (String.sub href 0 k, String.sub href k (String.length href - k))
        | None -> (href, "")
      in
      let path, rest =
        match String.index_opt path '?' with
        | Some k -> (String.sub path 0 k, String.sub path k (String.length path - k) ^ rest)
        | None -> (path, rest)
      in
      let bare =
        if String.ends_with ~suffix:"/" path && path <> "/" then
          String.sub path 0 (String.length path - 1)
        else path
      in
      if path <> "" && path.[0] = '/' && List.mem bare page_paths && bare <> "/" then
        (if slash then bare ^ "/" else bare) ^ rest
      else href
    in
    let writes = ref [] and moves = ref [] and removes = ref [] and dropped = ref [] in
    let stays = ref [] in
    List.iter (fun (d, _) -> removes := rel_join d "lfm.json" :: !removes) defaults;
    (* Go lfm's installed copies of its skills under [dir]; the new skills come from lfm skills
       install. *)
    let go_skills dir =
      List.iter
        (fun sd ->
          List.iter
            (fun e ->
              let r = rel_join dir (sd / e) in
              if
                String.starts_with ~prefix:"lfm-" e
                && Sys.file_exists (root / r / "SKILL.md")
                && not (List.mem r !removes)
              then removes := r :: !removes)
            (Fs.entries (root / rel_join dir sd)))
        skill_dirs
    in
    (* Templates are written in lfm fmt's canonical form, as compile expects them. *)
    let write path content =
      let content =
        if Filename.check_suffix path ".html" then
          match Lfm_tmpl.Canon.template ~file:path content with Ok t -> t | Error _ -> content
        else content
      in
      writes := (path, content) :: !writes
    in
    let translate inline_set (p, pg) =
      let urls =
        List.map (fun (k, u) -> (k, if site then in_form (site_href ~origin_ u) else u)) p.cfg.urls
      in
      let abs = root / p.dir in
      let partial name =
        let f = abs / name in
        if Sys.file_exists f then Option.map (fun s -> (f, s)) (Fs.read f) else None
      in
      let out =
        T.page
          ~inline:(fun n ->
            (not site) || List.mem ("", n) inline_set || List.mem (pg.new_dir, n) inline_set)
          {
            file = abs / "index.html.tmpl";
            source = p.source;
            partial;
            templates = p.templates;
            data = p.cfg.config;
            urls;
            browser_data = p.cfg.browser_data;
            renames = p.cfg.renames;
            offer_details = p.cfg.offer_details;
            printable = false;
            variants = [];
          }
      in
      (p, pg, urls, out)
    in
    (* A partial whose translation reads the same on two pages or more is one component: the
       version most pages share; a page whose copy reads differently, or the only page using one,
       has it written in where it was called. Writing an inner partial in place changes the outer's
       text, so this settles in a few rounds. [inline_set] holds (page, name), ("", name) for
       every page. *)
    let differing = Hashtbl.create 8 in
    let rec settle inline_set round =
      let outs = List.map (translate inline_set) placed in
      if not site then outs
      else begin
        let texts = Hashtbl.create 32 in
        List.iter
          (fun ((_ : project), (pg : page), _, (out : T.output)) ->
            List.iter
              (fun (c : T.component) ->
                let l = Option.value ~default:[] (Hashtbl.find_opt texts c.name) in
                if not (List.mem_assoc pg.new_dir l) then
                  Hashtbl.replace texts c.name ((pg.new_dir, c.html) :: l))
              out.components)
          outs;
        let more =
          Hashtbl.fold
            (fun name uses acc ->
              (* Pages by version, the most shared first. *)
              let versions =
                List.sort_uniq compare (List.map snd uses)
                |> List.map (fun text ->
                    ( text,
                      List.sort compare
                        (List.filter_map (fun (d, t) -> if t = text then Some d else None) uses) ))
                |> List.stable_sort (fun (_, a) (_, b) -> compare (List.length b) (List.length a))
              in
              (* A partial that names files by computed paths resolves them from the page that calls
                 it, so it is written into each page. *)
              if List.exists (fun (_, t) -> snd (references t)) uses then ("", name) :: acc
              else
                match versions with
                | [ (_, [ _ ]) ] | [] -> ("", name) :: acc
                | [ _ ] -> acc
                | (_, shared) :: others when List.length shared >= 2 ->
                    let own = List.concat_map snd others in
                    Hashtbl.replace differing name (shared, own);
                    List.map (fun d -> (d, name)) own @ acc
                | _ ->
                    Hashtbl.replace differing name ([], List.concat_map snd versions);
                    ("", name) :: acc)
            texts []
        in
        let more =
          more
          @ List.concat_map
              (fun ((_ : project), (pg : page), _, (out : T.output)) ->
                List.filter_map
                  (fun n ->
                    if List.mem (pg.new_dir, n) inline_set then None else Some (pg.new_dir, n))
                  out.lacking)
              outs
        in
        if more = [] || round > 8 then outs
        else settle (List.sort_uniq compare (inline_set @ more)) (round + 1)
      end
    in
    let page_outputs = settle [] 0 in
    List.iter
      (fun ((_ : project), _, _, (out : T.output)) ->
        List.iter
          (fun (f : T.finding) ->
            findings :=
              diag Migrate_rules.template f.file
                (if f.line > 0 then Printf.sprintf "Line %d: %s" f.line f.message else f.message)
                f.fix
              :: !findings)
          out.findings)
      page_outputs;
    (* What lfm's templates cannot hold as Go wrote it, where lfm's own structure check finds it:
       a block that splits an element (</tbody><tbody> inside an if), a tag split across branches. *)
    let structure file what html =
      match Lfm_tmpl.Parser.parse ~file html with
      | Error _ -> ()
      | Ok t -> (
          match Lfm_tmpl.Structure.build t with
          | Ok _ -> ()
          | Error d ->
              let near =
                match d.location with
                | Some { at = Some a; _ } -> (
                    match List.nth_opt (String.split_on_char '\n' html) (a.line - 1) with
                    | Some l ->
                        let l = String.trim l in
                        " Near: " ^ if String.length l > 120 then String.sub l 0 117 ^ "..." else l
                    | None -> "")
                | _ -> ""
              in
              findings :=
                diag Migrate_rules.template file
                  (Printf.sprintf "%s has no form in lfm's templates: %s%s" what d.message near)
                  "Rewrite that spot in the Go template so each block holds whole elements (two \
                   ranges instead of a block that closes and reopens one), then migrate."
                :: !findings)
    in
    List.iter
      (fun ((p : project), _, _, (out : T.output)) ->
        (* A page whose translation already reported a problem is not checked twice. *)
        if out.findings = [] then
          structure
            (Filename.concat (Filename.dirname p.file) "index.html.tmpl")
            "The page" out.html;
        List.iter
          (fun (c : T.component) -> structure c.from ("The partial " ^ c.name) c.html)
          out.components)
      page_outputs;
    (* Worth unifying: a partial most pages share is the site's (a header, a footer); one a few
       pages happen to name alike is theirs. *)
    Hashtbl.fold (fun name v acc -> (name, v) :: acc) differing []
    |> List.sort compare
    |> List.iter (fun (name, (shared, own)) ->
        if List.length shared + List.length own >= Stdlib.max 3 ((List.length placed + 1) lsr 1)
        then
          findings :=
            Rule.report Migrate_rules.variant
              (if shared = [] then
                 Printf.sprintf
                   "The partial %s reads differently on each of its %d pages, so each holds its \
                    own copy."
                   name (List.length own)
               else
                 Printf.sprintf
                   "The partial %s reads differently on %s, so %s; %s the shared component." name
                   (String.concat ", " own)
                   (if List.length own = 1 then "that page keeps its own copy"
                    else "those pages keep their own copies")
                   (match shared with
                   | [ _ ] -> "1 page calls"
                   | l -> Printf.sprintf "%d pages call" (List.length l)))
              ~fix:
                "Make the copies call the shared component, passing what differs as inputs, and \
                 remove the copies."
            :: !findings);
    (* The built-in footer, where Go put it: before the trailing scripts of the body. *)
    let with_footer (p, pg, urls, (out : T.output)) =
      match p.cfg.footer with
      | None -> (p, pg, urls, out, None)
      | Some f ->
          let html, css = Footer.component ~urls f in
          let call = if site then "{{ fox_footer() }}" else html in
          let insert_at =
            match Text.find out.html {|<script type="application/json" id="product-data">|} with
            | Some k -> Some k
            | None ->
                let rec last from acc =
                  match Text.find ~from out.html "</body>" with
                  | Some k -> last (k + 1) (Some k)
                  | None -> acc
                in
                last 0 None
          in
          let page_html =
            match insert_at with
            | Some k ->
                String.sub out.html 0 k ^ call ^ String.sub out.html k (String.length out.html - k)
            | None -> out.html ^ call
          in
          let comps =
            if site then
              out.components @ [ { T.name = "fox_footer"; html; css = []; js = []; from = p.file } ]
            else out.components
          in
          (p, pg, urls, { out with html = page_html; components = comps }, Some css)
    in
    let page_outputs = List.map with_footer page_outputs in
    (* Components across pages: each reads the same on every page that calls it. *)
    let component_pages = Hashtbl.create 32 in
    List.iter
      (fun ((_ : project), (pg : page), _, (out : T.output), _) ->
        List.iter
          (fun (c : T.component) ->
            let _, pages =
              Option.value ~default:(c.html, []) (Hashtbl.find_opt component_pages c.name)
            in
            Hashtbl.replace component_pages c.name (c.html, pg.new_dir :: pages))
          out.components)
      page_outputs;
    (* Components' files: the files their markup names, from the pages that call them. *)
    Hashtbl.iter
      (fun final (html, pages) ->
        let pages = List.sort_uniq compare pages in
        let dir = rel_join site_dir ("_shared" / final) in
        write (dir / (final ^ ".html")) html;
        if final = "fox_footer" || String.starts_with ~prefix:"fox_footer_" final then
          begin match
            List.find_opt
              (fun ((_ : project), pg, _, _, _) -> List.mem pg.new_dir pages)
              page_outputs
          with
          | Some (_, _, _, _, Some css) -> write (dir / (final ^ ".css")) css
          | _ -> ()
          end;
        let refs, _ = references html in
        List.iter
          (fun r ->
            let sources =
              List.filter_map
                (fun ((p : project), (pg : page), _, _, _) ->
                  if List.mem pg.new_dir pages then Fs.read (root / p.dir / r) else None)
                page_outputs
            in
            match List.sort_uniq compare sources with
            | [ bytes ] -> write (dir / r) bytes
            | []
              when not
                     (List.mem (Filename.extension r)
                        [
                          ".webp";
                          ".jpg";
                          ".jpeg";
                          ".png";
                          ".svg";
                          ".gif";
                          ".avif";
                          ".mp4";
                          ".webm";
                          ".pdf";
                        ]) ->
                ()
            | [] ->
                findings :=
                  Rule.report Migrate_rules.template
                    ~at:(Diagnostic.file (root / dir / (final ^ ".html")))
                    (Printf.sprintf "The component %s names %s, which no page calling it has." final
                       r)
                    ~fix:"Add the file or fix the reference."
                  :: !findings
            | _ ->
                findings :=
                  Rule.report Migrate_rules.variant
                    ~at:(Diagnostic.file (root / dir / (final ^ ".html")))
                    (Printf.sprintf
                       "The pages calling %s hold different files at %s; the first is used." final r)
                    ~fix:"Keep one version of the file."
                  :: !findings;
                write (dir / r) (List.hd sources))
          refs;
        Hashtbl.replace component_pages final (html, pages))
      (Hashtbl.copy component_pages);
    (* Config: each page's, and a site's root. *)
    let translate_jsonld urls (p : project) s =
      let out =
        T.page
          ~inline:(fun _ -> true)
          {
            file = p.file;
            source = s;
            partial = (fun _ -> None);
            templates = [];
            data = p.cfg.config;
            urls;
            browser_data = [];
            renames = p.cfg.renames;
            offer_details = p.cfg.offer_details;
            printable = false;
            variants = [];
          }
      in
      List.iter
        (fun (f : T.finding) ->
          findings := diag Migrate_rules.template p.file ("jsonld: " ^ f.message) f.fix :: !findings)
        out.findings;
      out.html
    in
    (* A map a template ranges over keeps Go's order: its keys sorted. *)
    let rec sort_at path (j : J.t) =
      match (path, j) with
      | [], `Assoc l -> `Assoc (List.stable_sort (fun (a, _) (b, _) -> compare a b) l)
      | k :: rest, `Assoc l ->
          `Assoc (List.map (fun (k', v) -> if k' = k then (k', sort_at rest v) else (k', v)) l)
      | _, j -> j
    in
    (* Each page's deliverables in their new formats: files written and removed, config fields,
       findings (Deliverables). *)
    let deliverables =
      List.map
        (fun ((p : project), _, _, _, _) ->
          let language =
            match p.cfg.config with
            | `Assoc l -> (
                match List.assoc_opt "language" l with Some (`String s) -> s | _ -> "en")
            | _ -> "en"
          in
          let r = Deliverables.page ~dir:(root / p.dir) ~language in
          List.iter
            (fun (rule, (f : T.finding)) ->
              findings :=
                diag rule f.file
                  (if f.line > 0 then Printf.sprintf "Line %d: %s" f.line f.message else f.message)
                  f.fix
                :: !findings)
            r.findings;
          r)
        page_outputs
    in
    (* deliverables.<key>: the fields set over Go's, a null field removed. *)
    let with_deliverables (r : Deliverables.result) (c : J.t) =
      if r.config = [] then c
      else
        let set (old : J.t) (fields : J.t) =
          match (old, fields) with
          | `Assoc o, `Assoc f ->
              let o = List.filter (fun (k, _) -> not (List.mem_assoc k f)) o in
              `Assoc (o @ List.filter (fun (_, v) -> v <> `Null) f)
          | _, f -> f
        in
        match c with
        | `Assoc l ->
            let d = match List.assoc_opt "deliverables" l with Some (`Assoc d) -> d | _ -> [] in
            let d =
              List.fold_left
                (fun d (k, fields) ->
                  let old = Option.value ~default:(`Assoc []) (List.assoc_opt k d) in
                  if List.mem_assoc k d then
                    List.map (fun (k', v) -> if k' = k then (k, set old fields) else (k', v)) d
                  else d @ [ (k, set old fields) ])
                d r.config
            in
            `Assoc
              (if List.mem_assoc "deliverables" l then
                 List.map (fun (k, v) -> if k = "deliverables" then (k, `Assoc d) else (k, v)) l
               else l @ [ ("deliverables", `Assoc d) ])
        | c -> c
    in
    (* Go's external urls, which templates now print from the config. *)
    let with_links urls (c : J.t) =
      match (List.filter (fun (_, u) -> T.is_external u) urls, c) with
      | [], c -> c
      | ext, `Assoc l ->
          `Assoc (l @ [ (T.external_key, `Assoc (List.map (fun (k, u) -> (k, `String u)) ext)) ])
      | _, c -> c
    in
    let configs =
      List.map2
        (fun ((p : project), (pg : page), urls, (out : T.output), _) r ->
          with_links urls
          @@ known_rules dropped pg.path
               (map_key "jsonld"
                  (jsonld (translate_jsonld urls p))
                  (with_deliverables r
                     (List.fold_left (fun c path -> sort_at path c) p.cfg.config out.sorted))))
        page_outputs deliverables
    in
    let with_slash (c : J.t) =
      match c with
      | `Assoc l when not slash -> `Assoc (l @ [ ("trailingSlash", `Bool false) ])
      | c -> c
    in
    let root_config, page_configs =
      if site then
        let s = Config.site ~base_url configs in
        (* Budgets: the site allows the most any page did, so each page only tightens. *)
        let budget_keys = Intensity.budgets in
        let page_budget (c : J.t) k =
          match c with
          | `Assoc l -> (
              match List.assoc_opt "budgets" l with
              | Some (`Assoc b) -> (
                  match List.assoc_opt k b with Some (`Int v) -> Some v | _ -> None)
              | _ -> None)
          | _ -> None
        in
        let highest k =
          List.fold_left
            (fun m c -> match page_budget c k with Some v -> max m v | None -> m)
            (Option.value ~default:0 (Intensity.budget Intensity.Balanced k))
            configs
        in
        let root_budgets =
          List.filter_map
            (fun k ->
              let h = highest k in
              if Some h = Intensity.budget Intensity.Restrained k then None else Some (k, `Int h))
            budget_keys
        in
        let root =
          if root_budgets = [] then s.root
          else
            match s.root with
            | `Assoc l ->
                let merged =
                  match List.assoc_opt "budgets" l with
                  | Some (`Assoc b) ->
                      `Assoc
                        (List.filter (fun (k, _) -> not (List.mem_assoc k root_budgets)) b
                        @ root_budgets)
                  | _ -> `Assoc root_budgets
                in
                `Assoc (List.remove_assoc "budgets" l @ [ ("budgets", merged) ])
            | j -> j
        in
        (root, s.pages)
      else (`Null, configs)
    in
    (* Files per page. *)
    List.iteri
      (fun i ((p : project), (pg : page), _, (out : T.output), footer_css) ->
        let nd = pg.new_dir in
        let abs = root / p.dir in
        write (rel_join nd "page.html") out.html;
        (* In order, each once. *)
        let css_imports =
          List.fold_left (fun acc x -> if List.mem x acc then acc else acc @ [ x ]) [] out.css
        in
        let css =
          List.map (fun f -> Printf.sprintf "@import \"./%s\";\n" f) css_imports
          @
          match footer_css with
          | Some _ when not site -> [ "@import \"./footer.css\";\n" ]
          | _ -> []
        in
        (match footer_css with
        | Some c when not site -> write (rel_join nd "footer.css") c
        | _ -> ());
        if css <> [] then write (rel_join nd "page.css") (String.concat "" css);
        let js_imports =
          List.fold_left (fun acc x -> if List.mem x acc then acc else acc @ [ x ]) [] out.js
        in
        if js_imports <> [] then
          write (rel_join nd "page.js")
            (String.concat ""
               (List.map
                  (fun f ->
                    if Sys.file_exists (abs / f) then Printf.sprintf "import \"./%s\";\n" f
                    else Printf.sprintf "import \"%s\";\n" f)
                  js_imports));
        List.iter
          (fun f ->
            if Sys.file_exists (abs / f) && List.mem f [ "page.css"; "page.js"; "page.html" ] then
              findings :=
                diag Migrate_rules.collision (abs / f)
                  (Printf.sprintf "%s exists in the Go project; lfm writes its own." f)
                  "Rename it and import it from the Go template's style or script helper."
                :: !findings)
          [ "page.html"; "page.css"; "page.js" ];
        write (rel_join nd "lfm.json")
          (json_text (root / nd / "lfm.json") (List.nth page_configs i));
        (* A page that moves leaves its old config behind for nothing: the new one replaces it. *)
        if nd <> p.dir then removes := rel_join p.dir "lfm.json" :: !removes;
        List.iter
          (function
            | Deliverables.Write (r, content) -> write (rel_join nd r) content
            | Deliverables.Remove r -> removes := rel_join p.dir r :: !removes)
          (List.nth deliverables i).ops;
        (* What the old layout needed. *)
        let gone =
          [
            "index.html.tmpl";
            "partials";
            "data";
            "output";
            "distribution";
            "AGENTS.md";
            "CLAUDE.md";
            ".lfm";
          ]
        in
        List.iter
          (fun g -> if Sys.file_exists (abs / g) then removes := rel_join p.dir g :: !removes)
          gone;
        go_skills p.dir;
        List.iter
          (fun (f, _) ->
            let r = Fs.relative ~base:root f in
            if not (List.exists (fun g -> inside ~dir:(rel_join p.dir g) r) gone) then
              removes := r :: !removes)
          p.templates;
        (* A site's page moves with lfm's own entries and what its markup and styles name; the rest
           (QA folders, scripts, notes) is not lfm's and stays where it is. *)
        let named =
          let refs, _ = references out.html in
          List.map (fun r -> List.hd (String.split_on_char '/' r)) (refs @ out.css @ out.js)
        in
        let moving top =
          List.mem top
            [
              "assets";
              "public";
              "research";
              "concept.md";
              "deliverables";
              "images";
              "fonts";
              "media";
            ]
          || List.mem top named
        in
        tree.files p.dir
        |> List.filter (fun r -> moving (List.hd (String.split_on_char '/' r)))
        |> List.iter (fun r ->
            let from = rel_join p.dir r in
            let removed = List.exists (fun g -> g = from || inside ~dir:g from) !removes in
            let written = List.mem_assoc (rel_join nd r) !writes in
            if (not removed) && r <> "lfm.json" then
              if nd = p.dir then (
                if not written then stays := from :: !stays
                  (* A file written anew in the new folder replaces its original. *))
              else if written then removes := from :: !removes
              else moves := (from, rel_join nd r) :: !moves))
      page_outputs;
    (* Go lfm installed its skills at the project's root too. *)
    List.iter go_skills (List.sort_uniq compare [ ""; site_dir ]);
    if site then begin
      write
        (rel_join site_dir "lfm-root.json")
        (json_text (root / site_dir / "lfm-root.json") (with_slash root_config));
      write (rel_join site_dir "AGENTS.md") Lfm_compile.Init.agents;
      write (rel_join site_dir "CLAUDE.md") "@AGENTS.md\n"
    end;
    (* What is not lfm's: top-level entries no page lies in. *)
    let lfm_dirs = List.map (fun (p, _, _, _, _) -> p.dir) page_outputs in
    let kept =
      (* A page at the root: its own entries are listed below, as every page's are. *)
      if List.mem "" lfm_dirs then []
      else
        tree.entries ""
        |> List.filter (fun name ->
            (not (List.mem name [ ".git"; "lfm-root.json"; "AGENTS.md"; "CLAUDE.md"; "_shared" ]))
            && (not (List.exists (fun d -> d = name || inside ~dir:name d) lfm_dirs))
            && not (List.exists (fun (w, _) -> w = name || inside ~dir:name w) !writes))
    in
    let kept =
      (* A folder that held pages and holds something else too is listed by what else. *)
      kept
      @ List.concat_map
          (fun name ->
            if List.exists (fun d -> d <> name && inside ~dir:name d) lfm_dirs then
              tree.entries name
              |> List.map (fun e -> name / e)
              |> List.filter (fun e ->
                  not (List.exists (fun d -> d = e || inside ~dir:e d) lfm_dirs))
            else [])
          (tree.entries "")
    in
    (* Every folder a move or removal may leave empty goes once it is, deepest first: a moved
       page's old folder and the folders around it, an assets/ whose files all moved, the skill
       folders Go lfm's copies were in. What is not lfm's keeps a folder (and is listed). *)
    let prune =
      let rec ancestors r =
        let d = Filename.dirname r in
        if d = "." || d = "/" || d = "" then [] else d :: ancestors d
      in
      List.concat_map ancestors (List.map fst !moves @ !removes)
      |> List.filter (fun d -> d <> site_dir)
      |> List.sort_uniq (fun a b -> compare (String.length b, b) (String.length a, a))
    in
    (* What is not lfm's in each page's folder: it stays where it is, and is listed. *)
    let left_behind =
      List.concat_map
        (fun ((p : project), _, _, _, _) ->
          let goes r =
            List.exists (fun x -> x = r || inside ~dir:x r) !removes
            || List.exists (fun (from, _) -> from = r) !moves
            || List.mem r !stays || List.mem_assoc r !writes
            || r = rel_join p.dir "lfm.json"
          in
          let holds r =
            List.exists (fun x -> inside ~dir:r x) !removes
            || List.exists (fun (from, _) -> inside ~dir:r from) !moves
            || List.exists (fun x -> inside ~dir:r x) !stays
          in
          (* What remains of an entry: itself when none of it is lfm's, else what remains inside. *)
          let rec remains r =
            if goes r then []
            else if holds r then List.concat_map (fun e -> remains (r / e)) (tree.entries r)
            else [ r ]
          in
          List.concat_map
            (fun e -> if e = ".git" then [] else remains (rel_join p.dir e))
            (tree.entries p.dir))
        page_outputs
    in
    let kept = List.filter (fun k -> not (List.exists (fun d -> k = d) prune)) kept @ left_behind in
    let components =
      Hashtbl.fold (fun name (_, pages) acc -> (name, pages) :: acc) component_pages []
      |> List.sort compare
    in
    Ok
      {
        root;
        site;
        site_dir;
        pages = List.map (fun (_, pg, _, _, _) -> pg) page_outputs;
        components;
        writes = List.rev !writes;
        moves = List.rev !moves;
        stays = List.rev !stays;
        slash;
        removes = List.sort_uniq compare !removes;
        kept = List.sort_uniq compare kept;
        prune;
        dropped = List.rev !dropped;
        findings = List.rev !findings;
      }
  end

let%fixture with_pages f =
  Lfm_testkit.with_temp_dir "plan" @@ fun root ->
  let page dir path =
    Fs.mkdir_p (root / dir);
    Fs.write_atomic
      (root / dir / "lfm.json")
      (Printf.sprintf
         {|{"title":"Test","url":"https://c.dev/%s","language":"en","description":"Example"}|} path);
    Fs.write_atomic (root / dir / "index.html.tmpl") "<html><body>{{.title}}</body></html>"
  in
  f root page (fun () -> Result.get_ok (make root))

let%fixture has rule plan =
  List.exists (fun (d : Diagnostic.t) -> d.rule = Rule.id rule) plan.findings

let%test "one inventory keeps aliases, cycles and inaccessible folders out of discovery" =
  with_pages @@ fun root page plan ->
  page "a/child" "";
  page "a-b" "about";
  page "vendor/copy" "";
  Unix.symlink "a" (root / "alias");
  Unix.symlink "../.." (root / "a/child/parent");
  Unix.mkdir (root / "closed") 0o000;
  Fun.protect ~finally:(fun () -> Unix.chmod (root / "closed") 0o700) @@ fun () ->
  let p = plan () in
  errors p = 0
  && List.map (fun pg -> pg.old_dir) p.pages = [ "a/child"; "a-b" ]
  && p.kept = [ "a/child/parent"; "alias"; "closed"; "vendor" ]

let%test "a nested copy and a sibling claiming the same URL are distinct refusals" =
  with_pages @@ fun _ page plan ->
  page "a" "";
  page "b" "";
  let duplicate = plan () in
  page "b" "about";
  let siblings = plan () in
  page "a/copy" "";
  let nested = plan () in
  has Migrate_rules.duplicate duplicate
  && (not (has Migrate_rules.nested duplicate))
  && errors siblings = 0
  && has Migrate_rules.nested nested
  && not (has Migrate_rules.duplicate nested)

let%test "reuse own folders, move assets in order, keep notes and refuse occupied destinations" =
  with_pages @@ fun root page plan ->
  page "index" "";
  page "about" "about";
  Fs.mkdir_p (root / "index/assets/.private");
  let files = [ "assets/.private/a"; "assets/z" ] in
  List.iter (fun file -> Fs.write_atomic (root / "index" / file) "mine") ("notes" :: files);
  let own = plan () in
  Fs.write_atomic (root / "other") "keep";
  let moved = plan () in
  List.iter (fun dir -> Unix.mkdir (root / dir) 0o700) [ "site"; "web"; "www" ];
  let blocked = plan () in
  errors own = 0
  && own.moves = [] && own.site_dir = ""
  && errors moved = 0
  && moved.site_dir = "site"
  && moved.kept = [ "index/notes"; "other" ]
  && moved.moves = List.map (fun file -> ("index" / file, "site/index" / file)) files
  && has Migrate_rules.collision blocked

let%test "a linked input folder is never silently removed as empty" =
  with_pages @@ fun root page plan ->
  page "a" "";
  Unix.mkdir (root / "shared") 0o700;
  Unix.symlink "../shared" (root / "a/data");
  has Migrate_rules.config (plan ())

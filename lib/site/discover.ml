open Lfm_base

type entry = { name : string; is_dir : bool }

type fs = {
  list : string -> entry list option;
  file : string -> bool;
  id : string -> string option;
  cwd : unit -> string;
}

type page = { path : string; dir : string; products : string list }

type project =
  | Standalone of page
  | Site of { root : string; pages : page list; scope : string list; components : string list }

let template (p : page) = Filename.concat p.dir "page.html"
let known_underscore = [ "_shared"; "_output"; "_distribution"; "_public"; "_research" ]

(* Files a root or group folder may hold besides pages: lfm's own and the site's agent files. *)
let root_files =
  [
    "lfm-root.json";
    "AGENTS.md";
    "CLAUDE.md";
    "concept.md";
    (* A site's scripts may use any package manager: its manifest and lock file stay at the root. *)
    "package.json";
    "package-lock.json";
    "npm-shrinkwrap.json";
    "pnpm-lock.yaml";
    "pnpm-workspace.yaml";
    "yarn.lock";
    "bun.lock";
    "bun.lockb";
  ]

let is_slug s =
  s <> ""
  && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) s
  && s.[0] <> '-'
  && s.[String.length s - 1] <> '-'
  && not (List.mem "" (String.split_on_char '-' s))

let slugify s = Slug.make ~fallback:"page" s

let join a b =
  if a = "" || a = "." then b else if String.ends_with ~suffix:"/" a then a ^ b else a ^ "/" ^ b

let has entries name = List.exists (fun e -> e.name = name && not e.is_dir) entries
let hidden n = String.length n > 0 && n.[0] = '.'
let finding rule file message fix = Rule.at rule file message ~fix

(* Of an absolute, normalised path; the parent of "/" is "/". *)
let parent path =
  match String.rindex_opt path '/' with Some 0 | None -> "/" | Some i -> String.sub path 0 i

let base path =
  match String.rindex_opt path '/' with
  | Some i -> String.sub path (i + 1) (String.length path - i - 1)
  | None -> path

(* A build profile's name (lfm compile --profile): a slug, as in lfm.preview.json. *)
let profile_name name = is_slug name

(* After [prefix] and before [suffix], a profile's name. *)
let profiled ~prefix ~suffix name =
  let n = String.length name and a = String.length prefix and b = String.length suffix in
  n > a + b
  && String.starts_with ~prefix name && String.ends_with ~suffix name
  && profile_name (String.sub name a (n - a - b))

let profile_root_file = profiled ~prefix:"lfm-root." ~suffix:".json"

(* A profile's output and store packages beside the site's own. *)
let profile_folder name =
  profiled ~prefix:"_output-" ~suffix:"" name || profiled ~prefix:"_distribution-" ~suffix:"" name

(* What one entry of a root or group folder is. *)
type kind =
  | Skip  (** hidden, an agent file at the root, a known `_` folder, node_modules *)
  | Shared of string list  (** _shared/: the component names in it *)
  | Page of page * Diagnostic.t list  (** with the pages wrongly nested inside it *)
  | Group of { url : string; dir : string }
  | Violation of Diagnostic.t

let subdirs entries = List.filter (fun c -> c.is_dir && not (hidden c.name)) entries

let underscore fs ~at_root p name =
  if not at_root then
    Violation
      (finding Site_rules.structure p
         (Printf.sprintf "%s/ belongs at the site's root, not in a group." name)
         "Move it to the root.")
  else if name = "_shared" then
    Shared (List.map (fun c -> c.name) (subdirs (Option.value (fs.list p) ~default:[])))
  else if List.mem name known_underscore || profile_folder name then Skip
  else
    let known = String.concat ", " known_underscore in
    Violation
      (finding Site_rules.structure p
         (Printf.sprintf "%s/ is not a folder lfm knows." name)
         (match Fuzzy.closest ~max:2 name known_underscore with
         | Some b -> Printf.sprintf "Did you mean %s/? lfm's folders are %s." b known
         | None -> Printf.sprintf "lfm's folders are %s; page and group folders are slugs." known))

(* A Go lfm project (rewrite/migrate.md 4.1): its template where page.html would be. lfm reads none
   of it, and lfm migrate translates it. *)
let go_project entries =
  has entries "lfm.json" && has entries "index.html.tmpl" && not (has entries "page.html")

let go_finding dir =
  finding Site_rules.config_retired (join dir "index.html.tmpl")
    "This is a Go lfm project (index.html.tmpl beside lfm.json, no page.html), which lfm does not \
     read."
    "Run lfm migrate here to see the plan, then lfm migrate --write to translate it; lfm skills \
     migrate guides the whole move."

(* The Go projects among the folders below [dir], two levels deep (pages/x/, pages/group/x/): what a
   folder of Go pages holds. Never deeper, so a stray run in a large folder stays quick. *)
let go_projects fs dir entries =
  let rec below depth d entries =
    List.concat_map
      (fun c ->
        let p = join d c.name in
        if c.name = "node_modules" then []
        else
          match fs.list p with
          | Some cs when go_project cs -> [ p ]
          | Some cs when depth > 1 -> below (depth - 1) p cs
          | _ -> [])
      (subdirs entries)
  in
  below 2 dir entries

(* A slug folder: a page when it holds lfm.json, a group otherwise. *)
let slug_folder fs ~url p name =
  let seg = if name = "index" then url else join url name in
  match fs.list p with
  | Some sub when go_project sub -> Violation (go_finding p)
  | Some sub when has sub "lfm.json" ->
      let path = if seg = "" then "/" else "/" ^ seg in
      (* A page under it at any depth (research/x/, a/b/c/) would never compile: each is reported.
         Folders are walked once each, symlink cycles included; node_modules is not a page's. *)
      let seen = Hashtbl.create 8 in
      (* The page itself counts as walked: a link back to it (self -> .) is no page inside it. *)
      Option.iter (fun i -> Hashtbl.replace seen i ()) (fs.id p);
      let rec nested acc d entries =
        List.fold_left
          (fun acc c ->
            let q = join d c.name in
            let fresh =
              match fs.id q with
              | Some i when Hashtbl.mem seen i -> false
              | Some i ->
                  Hashtbl.replace seen i ();
                  true
              | None -> true
            in
            if c.name = "node_modules" || not fresh then acc
            else
              match fs.list q with
              | Some cs when has cs "lfm.json" ->
                  finding Site_rules.structure q
                    (Printf.sprintf "%s/ is a page inside the page %s; pages never contain pages."
                       (String.sub q (String.length p + 1) (String.length q - String.length p - 1))
                       path)
                    (Printf.sprintf "Move it beside %s/, or into a group folder." name)
                  :: acc
              | Some cs -> nested acc q cs
              | None -> acc)
          acc (subdirs entries)
      in
      let nested = List.rev (nested [] p sub) in
      Page ({ path; dir = p; products = [] }, nested)
  | _ when name = "index" ->
      Violation
        (finding Site_rules.structure p "index/ has no lfm.json; it can only be a page."
           "Add its lfm.json, or remove the folder.")
  | _ -> Group { url = seg; dir = p }

let classify fs ~url ~dir ~at_root e =
  let p = join dir e.name in
  if hidden e.name then Skip
  else if not e.is_dir then
    if at_root && (List.mem e.name root_files || profile_root_file e.name) then Skip
    else
      Violation
        (finding Site_rules.structure p
           (Printf.sprintf "%s sits in a %s folder, which holds only pages." (Text.quote e.name)
              (if at_root then "site's root" else "group"))
           "Move it into the page that uses it, or into _shared/ if several pages do.")
  else if String.starts_with ~prefix:"_" e.name then underscore fs ~at_root p e.name
  else if e.name = "node_modules" && at_root then Skip
  else if not (is_slug e.name) then
    Violation
      (finding Site_rules.structure p
         (Printf.sprintf "%s/ is not a slug, so it cannot be a URL." e.name)
         (Printf.sprintf "Rename it to %s/: lowercase letters, digits and single dashes."
            (slugify e.name)))
  else slug_folder fs ~url p e.name

type acc = { pages : page list; comps : string list; errs : Diagnostic.t list }

(* Walk a root or group folder: pages, groups, lfm's own `_` folders, and every violation. *)
let rec walk ~seen fs ~url ~dir ~at_root acc =
  let ident = fs.id dir in
  if match ident with Some i -> Hashtbl.mem seen i | None -> false then
    {
      acc with
      errs =
        finding Site_rules.structure dir
          "This folder links back to a folder already in the site (a symlink cycle)."
          "Remove the symlink, or point it outside the site's folders."
        :: acc.errs;
    }
  else (
    Option.iter (fun i -> Hashtbl.replace seen i ()) ident;
    List.fold_left
      (fun acc e ->
        match classify fs ~url ~dir ~at_root e with
        | Skip -> acc
        | Shared names -> { acc with comps = List.rev_append names acc.comps }
        | Page (page, nested) ->
            { acc with pages = page :: acc.pages; errs = List.rev_append nested acc.errs }
        | Group g -> walk ~seen fs ~url:g.url ~dir:g.dir ~at_root:false acc
        | Violation d -> { acc with errs = d :: acc.errs })
      acc
      (Option.value (fs.list dir) ~default:[]))

(* From the starting folder upwards: the root is the first folder with lfm-root.json, reached through
   group folders only. *)
let find_root fs start =
  let rec up dir steps =
    (* Two file checks per folder on the way up, never a listing: a parent such as the system's
       temporary folder or ~/Downloads may hold thousands of entries. *)
    if fs.file (join dir "lfm-root.json") then Some (dir, steps)
    else
      let p = parent dir in
      if p = dir then None
      else
        (* Only a group (a slug folder without lfm.json) or the starting page may be passed through. *)
        let passable = steps = [] || (is_slug (base dir) && not (fs.file (join dir "lfm.json"))) in
        if passable then up p (base dir :: steps) else None
  in
  up start []

(* Keep the first component below deliverables, even for bundles that exist only
   in config. Discovery still starts at the page that supplies the context. *)
let page_of_deliverable fs start =
  let rec up child dir =
    let p = parent dir in
    if p = dir then (start, [])
    else if base dir = "deliverables" && fs.file (join p "lfm.json") then (p, child)
    else up [ base dir ] p
  in
  up [] start

let discover fs start =
  let start, products = page_of_deliverable fs (Fs.absolute ~cwd:(fs.cwd ()) start) in
  let sort = List.sort (fun a b -> compare a.path b.path) in
  match fs.list start with
  | None when fs.file start ->
      Error
        [
          finding Site_rules.structure start "This is a file, not a folder."
            (Printf.sprintf "Name the folder it is in: %s." (Filename.dirname start));
        ]
  | None ->
      Error
        [
          finding Site_rules.structure start "This folder does not exist."
            "Run lfm in a page, group or site root.";
        ]
  | Some entries -> (
      match find_root fs start with
      | None when go_project entries -> Error [ go_finding start ]
      | None when has entries "lfm.json" -> Ok (Standalone { path = "/"; dir = start; products })
      | None ->
          let shared = List.exists (fun e -> e.is_dir && e.name = "_shared") entries in
          let go = if shared then [] else go_projects fs start entries in
          Error
            [
              (if go <> [] then
                 let pre = if String.ends_with ~suffix:"/" start then start else start ^ "/" in
                 let rel p =
                   String.sub p (String.length pre) (String.length p - String.length pre) ^ "/"
                 in
                 let n = List.length go in
                 let named = List.filteri (fun i _ -> i < 3) (List.map rel go) in
                 finding Site_rules.config_retired start
                   (Printf.sprintf
                      "This folder holds Go lfm projects, which lfm does not read: %s%s."
                      (String.concat ", " named)
                      (if n > 3 then Printf.sprintf " and %d more" (n - 3) else ""))
                   "Run lfm migrate here to see the plan, then lfm migrate --write to translate \
                    them into one site; lfm skills migrate guides the whole move."
               else if shared then
                 finding Site_rules.structure (join start "_shared")
                   "_shared/ without lfm-root.json beside it."
                   "Add lfm-root.json (it may be {}) to make this folder a site's root."
               else
                 finding Site_rules.structure start "No lfm page or site here."
                   "Run lfm init to create a page here, or run lfm in a page or site folder.");
            ]
      | Some (root, steps) ->
          let rel = String.concat "/" steps in
          let { pages; comps; errs } =
            walk ~seen:(Hashtbl.create 16) fs ~url:"" ~dir:root ~at_root:true
              { pages = []; comps = []; errs = [] }
          in
          let within p =
            let base = join root rel in
            rel = "" || p.dir = base
            || (products = [] && String.starts_with ~prefix:(base ^ "/") p.dir)
          in
          if errs <> [] then Error (List.rev errs)
          else
            let pages =
              sort pages |> List.map (fun p -> if within p then { p with products } else p)
            in
            Ok
              (Site
                 {
                   root;
                   pages;
                   scope = List.map (fun p -> p.path) (List.filter within pages);
                   components = List.sort compare comps;
                 }))

(* ── Tests over an in-memory tree ── *)

let%fixture mem paths =
  let dirs = Hashtbl.create 32 in
  let add_entry d e =
    let l = Option.value (Hashtbl.find_opt dirs d) ~default:[] in
    if not (List.mem e l) then Hashtbl.replace dirs d (l @ [ e ])
  in
  List.iter
    (fun p ->
      let parts = String.split_on_char '/' p in
      let rec go dir = function
        | [] -> ()
        | [ "" ] -> ()
        | [ f ] -> add_entry dir { name = f; is_dir = false }
        | d :: rest ->
            add_entry dir { name = d; is_dir = true };
            if not (Hashtbl.mem dirs (join dir d)) then Hashtbl.replace dirs (join dir d) [];
            go (join dir d) rest
      in
      if not (Hashtbl.mem dirs "/s") then Hashtbl.replace dirs "/s" [];
      go "/s" parts)
    paths;
  {
    list = (fun d -> Hashtbl.find_opt dirs d);
    file =
      (fun p ->
        match Hashtbl.find_opt dirs (Filename.dirname p) with
        | Some es -> has es (Filename.basename p)
        | None -> false);
    id = (fun d -> Some d);
    cwd = (fun () -> "/");
  }

let%fixture site () =
  mem
    [
      "lfm-root.json";
      "_shared/footer/footer.html";
      "index/lfm.json";
      "pricing/lfm.json";
      "blog/index/lfm.json";
      "blog/beating-the-average/lfm.json";
      "blog/beating-the-average/research/x.md";
    ]

let%test "a profile's root overlay and output folders are the site's own, other names still not" =
  let ok paths = match discover (mem paths) "/s" with Ok (Site _) -> true | _ -> false in
  ok
    [
      "lfm-root.json";
      "lfm-root.preview.json";
      "_output-preview/index.html";
      "_distribution-preview/x";
      "a/lfm.json";
      "a/lfm.preview.json";
    ]
  && (not (ok [ "lfm-root.json"; "lfm-root.Pre view.json"; "a/lfm.json" ]))
  && not (ok [ "lfm-root.json"; "_output-/x"; "a/lfm.json" ])

let%test "a root finds every page with its URL path" =
  let site = site () in
  match discover site "s" with
  | Ok (Site { pages; components; _ }) ->
      List.map (fun p -> p.path) pages = [ "/"; "/blog"; "/blog/beating-the-average"; "/pricing" ]
      && components = [ "footer" ]
  | _ -> false

let%test "a group handles the pages under it" =
  let site = site () in
  match discover site "s/blog" with
  | Ok (Site { scope; root; pages; _ }) ->
      root = "/s" && scope = [ "/blog"; "/blog/beating-the-average" ] && List.length pages = 4
  | _ -> false

let%test "relative starting folders resolve: ., a trailing slash, .." =
  let site = site () in
  let at cwd start =
    match discover { site with cwd = (fun () -> cwd) } start with
    | Ok (Site { root; scope; _ }) -> Some (root, scope)
    | _ -> None
  in
  at "/s/blog" "." = Some ("/s", [ "/blog"; "/blog/beating-the-average" ])
  && at "/s" "blog/" = Some ("/s", [ "/blog"; "/blog/beating-the-average" ])
  && at "/s/blog/beating-the-average" ".." = Some ("/s", [ "/blog"; "/blog/beating-the-average" ])
  && at "/s/pricing" "." = Some ("/s", [ "/pricing" ])

let%test "a page inside a site handles itself, with the site" =
  let site = site () in
  match discover site "s/blog/beating-the-average" with
  | Ok (Site { scope = [ p ]; _ }) -> p = "/blog/beating-the-average"
  | _ -> false

let%test "a page without a root is standalone" =
  match discover (mem [ "lfm.json"; "page.html" ]) "s" with
  | Ok (Standalone { path = "/"; _ }) -> true
  | _ -> false

let%test "a deliverable target selects just that product, standalone or in a site" =
  (match
     discover
       (mem [ "lfm.json"; "page.html"; "deliverables/printable/printable.html" ])
       "s/deliverables/printable"
   with
    | Ok (Standalone { dir = "/s"; products = [ "printable" ]; _ }) -> true
    | _ -> false)
  &&
  let site = mem [ "lfm-root.json"; "kit/lfm.json"; "kit/deliverables/printable/printable.html" ] in
  match discover site "s/kit/deliverables/printable" with
  | Ok (Site { scope = [ "/kit" ]; pages = [ { products = [ "printable" ]; _ } ]; _ }) -> true
  | _ -> false

let%test "violations are all reported, each with a fix" =
  match
    discover
      (mem
         [
           "lfm-root.json";
           "_shraed/x/x.html";
           "Blog_Posts/lfm.json";
           "notes.txt";
           "a/lfm.json";
           "a/b/lfm.json";
         ])
      "s"
  with
  | Error ds ->
      let fixes = List.map (fun (d : Diagnostic.t) -> d.fix) ds in
      List.length ds = 4
      && List.exists
           (fun f ->
             f
             = "Did you mean _shared/? lfm's folders are _shared, _output, _distribution, _public, \
                _research.")
           fixes
      && List.exists
           (fun f -> f = "Rename it to blog-posts/: lowercase letters, digits and single dashes.")
           fixes
  | Ok _ -> false

let%test "_shared without a root is an error" =
  match discover (mem [ "_shared/a/a.html" ]) "s" with
  | Error [ d ] -> d.message = "_shared/ without lfm-root.json beside it."
  | _ -> false

let%test "slugs" =
  List.for_all is_slug [ "a"; "a-b"; "2027"; "x1-y2" ]
  && (not (List.exists is_slug [ ""; "-a"; "a-"; "a--b"; "A"; "a_b" ]))
  && slugify "Blog_Posts" = "blog-posts"
  && slugify "  Hello  World!" = "hello-world"

let%test "a page nested at any depth inside a page is reported" =
  match
    discover (mem [ "lfm-root.json"; "a/lfm.json"; "a/sub/x/lfm.json"; "a/research/y.md" ]) "s"
  with
  | Error [ d ] -> d.message = "sub/x/ is a page inside the page /a; pages never contain pages."
  | _ -> false

let%test "join never doubles a slash" = join "/" "x" = "/x" && join "/a" "x" = "/a/x"

let%test "a link from a page back to itself is no page inside it" =
  let base = mem [ "lfm-root.json"; "a/lfm.json"; "a/self/x" ] in
  (* a/self is a symlink to a/: the same folder, listed again under another name. *)
  let alias d = if d = "/s/a/self" then "/s/a" else d in
  let fs = { base with list = (fun d -> base.list (alias d)); id = (fun d -> Some (alias d)) } in
  Result.is_ok (discover fs "s")

let%test "a file given as the folder to start from is named as a file" =
  match discover (mem [ "lfm-root.json"; "a/lfm.json" ]) "s/a/lfm.json" with
  | Error [ d ] -> d.message = "This is a file, not a folder."
  | _ -> false

let%test "a Go lfm project is config.retired, alone, in a site or in a folder of them" =
  let go (r : (project, Diagnostic.t list) result) =
    match r with Error [ d ] -> Some (Rule_id.to_string d.rule, d.message, d.location) | _ -> None
  in
  (match go (discover (mem [ "lfm.json"; "index.html.tmpl"; "qa/x/lfm.json" ]) "s") with
    | Some ("config.retired", m, Some { file = "/s/index.html.tmpl"; _ }) ->
        Text.contains m "Go lfm project"
    | _ -> false)
  && (match go (discover (mem [ "lfm-root.json"; "a/lfm.json"; "a/index.html.tmpl" ]) "s") with
    | Some ("config.retired", _, Some { file = "/s/a/index.html.tmpl"; _ }) -> true
    | _ -> false)
  &&
  let folder =
    mem
      [
        "a/lfm.json";
        "a/index.html.tmpl";
        "g/b/lfm.json";
        "g/b/index.html.tmpl";
        "c/lfm.json";
        "c/index.html.tmpl";
        "d/lfm.json";
        "d/index.html.tmpl";
        "BRIEF.md";
      ]
  in
  match go (discover folder "s") with
  | Some ("config.retired", m, _) ->
      m = "This folder holds Go lfm projects, which lfm does not read: a/, g/b/, c/ and 1 more."
  | _ -> false

let%test
    "a page with page.html beside an old index.html.tmpl is a page, and an empty folder no Go \
     project" =
  (match discover (mem [ "lfm.json"; "page.html"; "index.html.tmpl" ]) "s" with
    | Ok (Standalone _) -> true
    | _ -> false)
  &&
  match discover (mem [ "x/notes.md"; "y/z/w/lfm.json"; "y/z/w/index.html.tmpl" ]) "s" with
  | Error [ d ] -> d.message = "No lfm page or site here."
  | _ -> false

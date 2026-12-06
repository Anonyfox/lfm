open Lfm_base

type entry = { name : string; is_dir : bool }
type fs = { list : string -> entry list option; id : string -> string option }
type page = { path : string; dir : string }

type project =
  | Standalone of page
  | Site of { root : string; pages : page list; scope : string list; components : string list }

let known_underscore = [ "_shared"; "_output"; "_distribution"; "_public"; "_research" ]

(* Files a root or group folder may hold besides pages: lfm's own and the site's agent files. *)
let root_files =
  [ "lfm-root.json"; "AGENTS.md"; "CLAUDE.md"; "package.json"; "package-lock.json"; "concept.md" ]

let is_slug s =
  s <> ""
  && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) s
  && s.[0] <> '-'
  && s.[String.length s - 1] <> '-'
  && not (List.mem "" (String.split_on_char '-' s))

let slugify s =
  let b = Buffer.create (String.length s) in
  let dash = ref false in
  String.iter
    (fun c ->
      match Char.lowercase_ascii c with
      | ('a' .. 'z' | '0' .. '9') as c ->
          if !dash && Buffer.length b > 0 then Buffer.add_char b '-';
          dash := false;
          Buffer.add_char b c
      | _ -> dash := true)
    s;
  if Buffer.length b = 0 then "page" else Buffer.contents b

let join a b = if a = "" || a = "." then b else a ^ "/" ^ b
let has entries name = List.exists (fun e -> e.name = name && not e.is_dir) entries
let hidden n = String.length n > 0 && n.[0] = '.'

let finding ?(severity = Severity.Error) rule file message fix : Diagnostic.t =
  { rule = Rule_id.v rule; severity; location = Some { file; line = 1; column = 1 }; message; fix }

let parent path =
  match String.rindex_opt path '/' with
  | Some 0 -> "/"
  | Some i -> String.sub path 0 i
  | None -> "."

let base path =
  match String.rindex_opt path '/' with
  | Some i -> String.sub path (i + 1) (String.length path - i - 1)
  | None -> path

(* Walk a root or group folder: pages, groups, lfm's own `_` folders, and every violation. *)
let rec walk ?(seen = ref []) fs ~url ~dir ~at_root (pages, comps, errs) =
  let ident = fs.id dir in
  if ident <> None && List.mem ident !seen then
    ( pages,
      comps,
      finding "site.structure" dir
        "This folder links back to a folder already in the site (a symlink cycle)."
        "Remove the symlink, or point it outside the site's folders."
      :: errs )
  else (
    seen := ident :: !seen;
    match fs.list dir with
    | None -> (pages, comps, errs)
    | Some entries ->
        List.fold_left
          (fun (pages, comps, errs) e ->
            let p = join dir e.name in
            if hidden e.name then (pages, comps, errs)
            else if not e.is_dir then
              if at_root && List.mem e.name root_files then (pages, comps, errs)
              else
                ( pages,
                  comps,
                  finding "site.structure" p
                    (Printf.sprintf "%S sits in a %s folder, which holds only pages." e.name
                       (if at_root then "site's root" else "group"))
                    "Move it into the page that uses it, or into _shared/ if several pages do."
                  :: errs )
            else if e.name.[0] = '_' then
              if not at_root then
                ( pages,
                  comps,
                  finding "site.structure" p
                    (Printf.sprintf "%s/ belongs at the site's root, not in a group." e.name)
                    "Move it to the root."
                  :: errs )
              else if e.name = "_shared" then
                let names =
                  match fs.list p with
                  | Some l ->
                      List.filter_map
                        (fun c -> if c.is_dir && not (hidden c.name) then Some c.name else None)
                        l
                  | None -> []
                in
                (pages, comps @ names, errs)
              else if List.mem e.name known_underscore then (pages, comps, errs)
              else
                let best =
                  List.fold_left
                    (fun (bn, bd) k ->
                      let d = Fuzzy.distance e.name k in
                      if d < bd then (k, d) else (bn, bd))
                    ("", max_int) known_underscore
                in
                ( pages,
                  comps,
                  finding "site.structure" p
                    (Printf.sprintf "%s/ is not a folder lfm knows." e.name)
                    (if snd best <= 2 then
                       Printf.sprintf "Did you mean %s/? lfm's folders are %s." (fst best)
                         (String.concat ", " known_underscore)
                     else
                       Printf.sprintf "lfm's folders are %s; page and group folders are slugs."
                         (String.concat ", " known_underscore))
                  :: errs )
            else if e.name = "node_modules" && at_root then (pages, comps, errs)
            else if not (is_slug e.name) then
              ( pages,
                comps,
                finding "site.structure" p
                  (Printf.sprintf "%s/ is not a slug, so it cannot be a URL." e.name)
                  (Printf.sprintf "Rename it to %s/: lowercase letters, digits and single dashes."
                     (slugify e.name))
                :: errs )
            else
              let seg = if e.name = "index" then url else join url e.name in
              match fs.list p with
              | Some sub when has sub "lfm.json" ->
                  let path = if seg = "" then "/" else "/" ^ seg in
                  let errs =
                    List.fold_left
                      (fun errs c ->
                        if c.is_dir && not (hidden c.name) then
                          match fs.list (join p c.name) with
                          | Some cs when has cs "lfm.json" ->
                              finding "site.structure" (join p c.name)
                                (Printf.sprintf
                                   "%s/ is a page inside the page %s; pages never contain pages."
                                   c.name path)
                                (Printf.sprintf "Move it beside %s/, or into a group folder." e.name)
                              :: errs
                          | _ -> errs
                        else errs)
                      errs sub
                  in
                  ({ path; dir = p } :: pages, comps, errs)
              | _ when e.name = "index" ->
                  ( pages,
                    comps,
                    finding "site.structure" p "index/ has no lfm.json; it can only be a page."
                      "Add its lfm.json, or remove the folder."
                    :: errs )
              | _ -> walk ~seen fs ~url:seg ~dir:p ~at_root:false (pages, comps, errs))
          (pages, comps, errs) entries)

(* From the starting folder upwards: the root is the first folder with lfm-root.json, reached through
   group folders only. *)
let find_root fs start =
  let rec up dir steps =
    match fs.list dir with
    | Some entries when has entries "lfm-root.json" -> Some (dir, steps)
    | _ ->
        let p = parent dir in
        if p = dir || (p = "." && dir = ".") then None
        else
          (* Only a group (a slug folder without lfm.json) or the starting page may be passed through. *)
          let passable =
            steps = []
            || is_slug (base dir)
               && match fs.list dir with Some es -> not (has es "lfm.json") | None -> false
          in
          if passable then up p (base dir :: steps) else None
  in
  up start []

let discover fs start =
  let sort = List.sort (fun a b -> compare a.path b.path) in
  match fs.list start with
  | None ->
      Error
        [
          finding "site.structure" start "This folder does not exist."
            "Run lfm in a page, group or site root.";
        ]
  | Some entries -> (
      match find_root fs start with
      | None when has entries "lfm.json" -> Ok (Standalone { path = "/"; dir = start })
      | None ->
          let shared = List.exists (fun e -> e.is_dir && e.name = "_shared") entries in
          Error
            [
              (if shared then
                 finding "site.structure" (join start "_shared")
                   "_shared/ without lfm-root.json beside it."
                   "Add lfm-root.json (it may be {}) to make this folder a site's root."
               else
                 finding "site.structure" start "No lfm page or site here."
                   "Run lfm init to create a page here, or run lfm in a page or site folder.");
            ]
      | Some (root, steps) ->
          let rel = String.concat "/" steps in
          let pages, comps, errs = walk fs ~url:"" ~dir:root ~at_root:true ([], [], []) in
          let within p =
            rel = ""
            || p.dir = join root rel
            || String.length p.dir > String.length (join root rel)
               && String.sub p.dir 0 (String.length (join root rel) + 1) = join root rel ^ "/"
          in
          if errs <> [] then Error (List.rev errs)
          else
            let pages = sort pages in
            Ok
              (Site
                 {
                   root;
                   pages;
                   scope = List.map (fun p -> p.path) (List.filter within pages);
                   components = List.sort compare comps;
                 }))

(* ── Tests over an in-memory tree ── *)

let mem paths =
  let dirs = Hashtbl.create 32 in
  let add_entry d e =
    let l = try Hashtbl.find dirs d with Not_found -> [] in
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
      Hashtbl.replace dirs "s" (try Hashtbl.find dirs "s" with Not_found -> []);
      go "s" parts)
    paths;
  { list = (fun d -> Hashtbl.find_opt dirs d); id = (fun d -> Some d) }

let site =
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

let%test "a root finds every page with its URL path" =
  match discover site "s" with
  | Ok (Site { pages; components; _ }) ->
      List.map (fun p -> p.path) pages = [ "/"; "/blog"; "/blog/beating-the-average"; "/pricing" ]
      && components = [ "footer" ]
  | _ -> false

let%test "a group handles the pages under it" =
  match discover site "s/blog" with
  | Ok (Site { scope; root; pages; _ }) ->
      root = "s" && scope = [ "/blog"; "/blog/beating-the-average" ] && List.length pages = 4
  | _ -> false

let%test "a page inside a site handles itself, with the site" =
  match discover site "s/blog/beating-the-average" with
  | Ok (Site { scope = [ p ]; _ }) -> p = "/blog/beating-the-average"
  | _ -> false

let%test "a page without a root is standalone" =
  match discover (mem [ "lfm.json"; "page.html" ]) "s" with
  | Ok (Standalone { path = "/"; _ }) -> true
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

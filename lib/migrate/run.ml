(* Proof and writing (spec/migrate.md 5, 6). The plan's tree is staged in a temporary folder
   (lfm's files only, hard-linked where they exist), compiled in memory as lfm compile would, and
   each page's body compared with the old output/ of its Go project. Writing goes through a staging
   folder beside the project, then moves into place; nothing is left behind either way. *)
open Lfm_base

let ( / ) = Filename.concat
let inside ~dir path = dir = "" || path = dir || String.starts_with ~prefix:(dir ^ "/") path

(* ── The tree after migration, lfm's files only ── *)

(* Each file of the final tree: its path from the root and where its bytes are. *)
let final_tree (p : Plan.t) =
  let written = List.map (fun (path, bytes) -> (path, `Bytes bytes)) p.writes in
  let moved = List.map (fun (from, into) -> (into, `File (p.root / from))) p.moves in
  let in_place = List.map (fun path -> (path, `File (p.root / path))) p.stays in
  written @ moved @ in_place

let materialize dir tree =
  List.iter
    (fun (path, source) ->
      let target = dir / path in
      Fs.mkdir_p (Filename.dirname target);
      match source with
      | `Bytes b -> Out_channel.with_open_bin target (fun oc -> output_string oc b)
      | `File f -> (
          try Unix.link f target
          with Unix.Unix_error _ -> (
            match Fs.read f with
            | Some b -> Out_channel.with_open_bin target (fun oc -> output_string oc b)
            | None -> ())))
    tree

let temp_dir prefix =
  let base = Filename.get_temp_dir_name () in
  let rec go k =
    let d = base / Printf.sprintf "%s-%d-%d" prefix (Unix.getpid ()) k in
    if Sys.file_exists d then go (k + 1)
    else (
      Unix.mkdir d 0o700;
      d)
  in
  go 0

(* ── Comparing what a visitor sees ── *)

(* A media file by its stem: lfm names its copies stem-width-hash.ext, Go stem-width.ext or
   stem.ext, so the hash and every numeric suffix go. *)
let media_name src =
  let base =
    Filename.basename
      (match String.index_opt src '?' with Some k -> String.sub src 0 k | None -> src)
  in
  let ext = Filename.extension base in
  let rec strip stem =
    match String.rindex_opt stem '-' with
    | Some k ->
        let tail = String.sub stem (k + 1) (String.length stem - k - 1) in
        let digits =
          tail <> "" && String.for_all (function '0' .. '9' -> true | _ -> false) tail
        in
        let hash =
          String.length tail >= 8
          && String.for_all (function '0' .. '9' | 'a' .. 'f' -> true | _ -> false) tail
        in
        if digits || hash then strip (String.sub stem 0 k) else stem
    | None -> stem
  in
  strip (Filename.remove_extension base) ^ ext

let normal_href ~origin_ v =
  let v = String.trim v in
  let v =
    if origin_ <> "" && String.starts_with ~prefix:origin_ v then
      let r = String.sub v (String.length origin_) (String.length v - String.length origin_) in
      if r = "" then "/" else r
    else v
  in
  (* A relative href names a file, which lfm may rename and serve from /_assets/. *)
  if String.length v > 0 && v.[0] = '/' && List.mem "_assets" (String.split_on_char '/' v) then
    media_name v
  else if String.length v > 1 && v.[0] = '/' then
    (* A page with or without its trailing slash is the same page; the site writes one form. *)
    let cut =
      match String.index_opt v '?' with
      | Some k -> k
      | None -> ( match String.index_opt v '#' with Some k -> k | None -> String.length v)
    in
    let path = String.sub v 0 cut and rest = String.sub v cut (String.length v - cut) in
    let path =
      if String.length path > 1 && String.ends_with ~suffix:"/" path then
        String.sub path 0 (String.length path - 1)
      else path
    in
    path ^ rest
  else if String.contains v ':' || v = "" || v.[0] = '#' || v.[0] = '/' then v
  else media_name v

let landmarks =
  [ "header"; "nav"; "main"; "footer"; "h1"; "h2"; "h3"; "form"; "button"; "select"; "textarea" ]

(* A page body as a visitor meets it: words, links, media, controls and landmarks, in order. *)
let signature ?(page = fun _ -> None) ~origin_ (nodes : Lfm_html.Html.node list) =
  let out = ref [] in
  let add t = out := t :: !out in
  let rec go = function
    | Lfm_html.Html.Text t ->
        List.iter
          (fun w -> if w <> "" then add ("w " ^ w))
          (String.split_on_char ' ' (Text.squash (Lfm_html.Html.unescape t)))
    | Lfm_html.Html.Element { name; attrs; children; _ } ->
        let attr k = Option.join (List.assoc_opt k attrs) |> Option.map Lfm_html.Html.unescape in
        (* Go's built-in footer is lfm's, made from config; outputs from before it existed lack it. *)
        if
          List.mem name [ "script"; "style"; "noscript"; "template"; "head" ]
          || (name = "footer" && attr "class" = Some "fox-footer")
        then ()
        else begin
          if List.mem name landmarks then add ("<" ^ name ^ ">");
          (match (name, attr "href") with
          | "a", Some h ->
              add ("a " ^ normal_href ~origin_ (Option.value ~default:h (page (String.trim h))))
          | _ -> ());
          (match (name, attr "src") with
          | ("img" | "source" | "video" | "iframe"), Some s ->
              add ("m " ^ if String.starts_with ~prefix:"data:" s then "*" else media_name s)
          | _ -> ());
          (match name with
          | "input" ->
              add
                ("i "
                ^ Option.value ~default:"text" (attr "type")
                ^ " "
                ^ Option.value ~default:"" (attr "name"))
          | _ -> ());
          List.iter go children
        end
    | Lfm_html.Html.Origin (_, ns) -> List.iter go ns
    | _ -> ()
  in
  let rec body = function
    | [] -> None
    | Lfm_html.Html.Element { name = "body"; children; _ } :: _ -> Some children
    | Lfm_html.Html.Element { children; _ } :: rest -> (
        match body children with Some b -> Some b | None -> body rest)
    | Lfm_html.Html.Origin (_, ns) :: rest -> (
        match body ns with Some b -> Some b | None -> body rest)
    | _ :: rest -> body rest
  in
  List.iter go (Option.value ~default:nodes (body nodes));
  Array.of_list (List.rev !out)

(* lfm inlines small images as data: URIs, which stand for whatever file the old page named. *)
let same a b =
  let media = String.starts_with ~prefix:"m " in
  (* A link to a file, by its name; a page's path is compared whole. *)
  let link t =
    String.starts_with ~prefix:"a " t && (not (String.contains t '/')) && Filename.extension t <> ""
  in
  let stem t = Filename.remove_extension (String.sub t 2 (String.length t - 2)) in
  a = b
  || ((media a && media b) || (link a && link b))
     && (a = "m *" || b = "m *"
        (* lfm shortens a long file name: the shorter stem begins the longer. *)
        || Filename.extension a = Filename.extension b
           && String.length (stem a) >= 16
           && String.length (stem b) >= 16
           && (String.starts_with ~prefix:(stem a) (stem b)
              || String.starts_with ~prefix:(stem b) (stem a)))

let first_difference a b =
  let n = min (Array.length a) (Array.length b) in
  let rec go i =
    if i >= n then if Array.length a = Array.length b then None else Some i
    else if same a.(i) b.(i) then go (i + 1)
    else Some i
  in
  go 0

let around a i =
  let from = max 0 (i - 4) and upto = min (Array.length a) (i + 4) in
  String.concat " "
    (List.init (upto - from) (fun k ->
         let t = a.(from + k) in
         let t =
           if String.starts_with ~prefix:"w " t then String.sub t 2 (String.length t - 2) else t
         in
         let t = if String.length t > 60 then String.sub t 0 57 ^ "..." else t in
         if from + k = i then "»" ^ t ^ "«" else t))

let parse html =
  match
    Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = html; charset = Some "utf-8" }) ]
  with
  | Ok [ ((), Ok d) ] -> Some d.nodes
  | _ -> None

(* ── Proof ── *)

(* What a migration can break: templates, components, config and the site's structure. The new
   lfm's quality findings (design, printable, copy) are for lfm compile once it is written. *)
let from_migration (d : Diagnostic.t) =
  d.severity = Severity.Error
  && List.exists
       (fun prefix -> String.starts_with ~prefix (Rule_id.to_string d.rule))
       [ "template."; "component."; "site."; "page."; "config." ]

type proof = { ran : bool; findings : Diagnostic.t list; compared : int; unverified : string list }

(* Errors in where pages go: until they are fixed there is no tree to build. *)
let layout_errors (p : Plan.t) =
  List.exists
    (fun (d : Diagnostic.t) ->
      d.severity = Severity.Error
      && List.mem d.rule (List.map Rule.id Migrate_rules.[ nested; duplicate; collision ]))
    p.findings

let prove (p : Plan.t) =
  if layout_errors p then { ran = false; findings = []; compared = 0; unverified = [] }
  else
    let dir = temp_dir "lfm-migrate-proof" in
    Fun.protect
      ~finally:(fun () -> Fs.rm_rf dir)
      (fun () ->
        materialize dir (final_tree p);
        (* npm packages resolve as they would at the root. *)
        (if Sys.file_exists (p.root / "node_modules") then
           try Unix.symlink (p.root / "node_modules") (dir / "node_modules")
           with Unix.Unix_error _ -> ());
        let project_dir = if p.site then dir / p.site_dir else dir / (List.hd p.pages).new_dir in
        match Lfm_site.Discover.discover Lfm_compile.Project.fs project_dir with
        | Error ds ->
            {
              findings =
                List.map
                  (fun (d : Diagnostic.t) ->
                    Rule.report Migrate_rules.render
                      ("The migrated project does not build: " ^ d.message)
                      ~fix:d.fix)
                  ds;
              compared = 0;
              unverified = [];
              ran = true;
            }
        | Ok project ->
            let result = Lfm_par.run (fun par -> Lfm_compile.Build.compile ~par project) in
            let output path =
              List.find_map
                (fun (o : Lfm_compile.Output.t) ->
                  if o.path = path then
                    match o.body with Lfm_compile.Output.Bytes b -> Some b | _ -> None
                  else None)
                result.outputs
            in
            let origin_ =
              let config = p.root / (List.hd p.pages).old_dir / "lfm.json" in
              match Option.map Json.of_string (Fs.read config) with
              | Some (Ok (`Assoc l)) -> (
                  match List.assoc_opt "url" l with
                  | Some (`String u) -> (
                      match Href.parse u with
                      | Ok h -> h.scheme ^ "://" ^ Href.host_string h
                      | Error _ -> "")
                  | _ -> "")
              | _ -> ""
            in
            (* A page whose Go project already has an error reported: its cause is named. *)
            let reported (pg : Plan.page) =
              List.exists
                (fun (d : Diagnostic.t) ->
                  d.severity = Severity.Error
                  &&
                  match d.location with
                  | Some l -> inside ~dir:(p.root / pg.old_dir) l.file
                  | None -> false)
                p.findings
            in
            let findings = ref [] and compared = ref 0 and unverified = ref [] in
            List.iter
              (fun (pg : Plan.page) ->
                let old_out = p.root / pg.old_dir / "output" / "index.html" in
                let new_path =
                  let path = pg.path in
                  let path =
                    if path <> "/" && String.ends_with ~suffix:"/" path then
                      String.sub path 0 (String.length path - 1)
                    else path
                  in
                  if p.site then Lfm_site.Model.output_file ~slash:p.slash path else "index.html"
                in
                let mtime f = try Some (Unix.stat f).st_mtime with Unix.Unix_error _ -> None in
                (* An output older than its template shows an earlier page: not evidence. *)
                let stale =
                  match (mtime old_out, mtime (p.root / pg.old_dir / "index.html.tmpl")) with
                  | Some o, Some t -> o < t
                  | None, _ -> true
                  | Some _, None -> false
                in
                if reported pg then ()
                else
                  match (Fs.read old_out, output new_path) with
                  | Some old_html, Some new_html when not stale -> (
                      incr compared;
                      match (parse old_html, parse new_html) with
                      | Some a, Some b -> (
                          (* A relative link that lands on one of the site's pages is that page,
                             written either way. *)
                          let page h =
                            match Unify.resolve_path ~base:pg.path h with
                            | Some r ->
                                let bare =
                                  match String.index_opt r '#' with
                                  | Some k -> String.sub r 0 k
                                  | None -> r
                                in
                                if
                                  List.exists
                                    (fun (q : Plan.page) ->
                                      normal_href ~origin_ q.path = normal_href ~origin_ bare)
                                    p.pages
                                then Some r
                                else None
                            | None -> None
                          in
                          let sa = signature ~page ~origin_ a and sb = signature ~page ~origin_ b in
                          match first_difference sa sb with
                          | None -> ()
                          | Some i ->
                              findings :=
                                Rule.report Migrate_rules.render
                                  ~at:(Diagnostic.file (p.root / pg.new_dir / "page.html"))
                                  (Printf.sprintf
                                     "%s renders differently from its old output: old %s; new %s."
                                     pg.path
                                     (if i < Array.length sa then around sa i else "(ends)")
                                     (if i < Array.length sb then around sb i else "(ends)"))
                                  ~fix:
                                    "Compare the two pages there; report the template to lfm if \
                                     the translation is wrong."
                                :: !findings)
                      | _ -> ())
                  | _, None ->
                      (* Why, when no migration error says it: the build's first errors there. *)
                      let own =
                        List.filter
                          (fun (d : Diagnostic.t) ->
                            d.severity = Severity.Error
                            &&
                            match d.location with
                            | Some l -> inside ~dir:(dir / pg.new_dir) l.file
                            | None -> false)
                          result.findings
                      in
                      let why =
                        if List.exists from_migration own then ""
                        else
                          match own with
                          | [] -> ""
                          | l ->
                              ": "
                              ^ String.concat "; "
                                  (List.map
                                     (fun (d : Diagnostic.t) ->
                                       Rule_id.to_string d.rule ^ " "
                                       ^ Text.replace_all d.message ~sub:dir ~by:p.root)
                                     (List.filteri (fun i _ -> i < 2) l))
                      in
                      findings :=
                        Rule.report Migrate_rules.render
                          ~at:(Diagnostic.file (p.root / pg.new_dir / "page.html"))
                          (Printf.sprintf "%s does not build in the migrated project%s." pg.path
                             (if why = "" then "" else why))
                          ~fix:
                            "Read the migrate.render findings in its files; change the Go project \
                             so they pass, then migrate again."
                        :: !findings
                  | _ -> unverified := pg.path :: !unverified)
              p.pages;
            (* The build's own errors that come from the migration, at the files they will be. *)
            let build_errors =
              List.filter_map
                (fun (d : Diagnostic.t) ->
                  let quiet =
                    match d.location with
                    | Some l ->
                        List.exists
                          (fun (pg : Plan.page) ->
                            reported pg && inside ~dir:(dir / pg.new_dir) l.file)
                          p.pages
                    | None -> false
                  in
                  if quiet || not (from_migration d) then None
                  else
                    let place (l : Diagnostic.location) =
                      if inside ~dir l.file && l.file <> dir then
                        {
                          l with
                          file =
                            p.root
                            / String.sub l.file
                                (String.length dir + 1)
                                (String.length l.file - String.length dir - 1);
                        }
                      else l
                    in
                    Some
                      (Rule.report Migrate_rules.render ?at:(Option.map place d.location)
                         (Printf.sprintf "The migrated file fails %s: %s" (Rule_id.to_string d.rule)
                            d.message)
                         ~fix:
                           ("Change the Go source so the migrated file passes (lfm's advice: "
                          ^ d.fix
                          ^ "), then migrate again; report it to lfm if the translation is wrong.")))
                result.findings
            in
            {
              ran = true;
              findings = List.rev !findings @ build_errors;
              compared = !compared;
              unverified = List.rev !unverified;
            })

(* ── Writing ── *)

let git root args =
  let cmd = Filename.quote_command "git" ([ "-C"; root ] @ args) in
  let ic = Unix.open_process_in (cmd ^ " 2>/dev/null") in
  let out = In_channel.input_all ic in
  match Unix.close_process_in ic with Unix.WEXITED 0 -> Some out | _ -> None

let clean_tree root =
  match git root [ "rev-parse"; "--is-inside-work-tree" ] with
  | Some s when String.trim s = "true" -> (
      match git root [ "status"; "--porcelain"; "--untracked-files=normal"; "--"; "." ] with
      | Some out -> (
          (* Go lfm's untracked build output and caches are rebuilt, never restored. *)
          let rebuilt line =
            String.starts_with ~prefix:"?? " line
            && List.exists
                 (fun seg -> List.mem seg [ ".lfm"; "output"; "distribution" ])
                 (String.split_on_char '/' line)
          in
          match
            List.filter (fun l -> l <> "" && not (rebuilt l)) (String.split_on_char '\n' out)
          with
          | [] -> Ok ()
          | l ->
              Error
                (Printf.sprintf
                   "The git tree has %d uncommitted change%s (%s): commit or stash them first, so \
                    git can undo the migration."
                   (List.length l)
                   (if List.length l = 1 then "" else "s")
                   (String.trim (List.hd l))))
      | None -> Error "git could not read the tree's status.")
  | _ ->
      Error
        "The folder is not in a git repository: git is how a migration is undone (git init, \
         commit, then migrate)."

let apply (p : Plan.t) =
  match clean_tree p.root with
  | Error e -> Error e
  | Ok () ->
      (* Every new file is written beside the project first; only then does anything move. *)
      let stage = p.root / Printf.sprintf ".lfm-migrate-%d" (Unix.getpid ()) in
      Fun.protect
        ~finally:(fun () -> Fs.rm_rf stage)
        (fun () ->
          try
            List.iter
              (fun (path, bytes) ->
                let t = stage / path in
                Fs.mkdir_p (Filename.dirname t);
                Out_channel.with_open_bin t (fun oc -> output_string oc bytes))
              p.writes;
            List.iter
              (fun (from, into) ->
                let t = p.root / into in
                Fs.mkdir_p (Filename.dirname t);
                Unix.rename (p.root / from) t)
              p.moves;
            List.iter (fun r -> Fs.rm_rf (p.root / r)) p.removes;
            List.iter
              (fun (path, _) ->
                let t = p.root / path in
                Fs.mkdir_p (Filename.dirname t);
                Unix.rename (stage / path) t)
              p.writes;
            List.iter
              (fun d ->
                try if Fs.entries (p.root / d) = [] then Unix.rmdir (p.root / d)
                with Unix.Unix_error _ -> ())
              p.prune;
            Ok ()
          with
          | Unix.Unix_error (e, f, a) ->
              Error
                (Printf.sprintf "%s: %s %s (git restores the project)" (Unix.error_message e) f a)
          | Sys_error e -> Error (e ^ " (git restores the project)"))

(* ── Tests ── *)

let%fixture go_page dir =
  let put path text =
    Fs.mkdir_p (Filename.dirname (dir / path));
    Out_channel.with_open_bin (dir / path) (fun oc -> output_string oc text)
  in
  put "lfm.json"
    {|{"title": "Bar", "description": "Getränke kalkulieren.", "url": "https://bar.example/", "language": "de", "data": {"lead": "Preise für deine Karte."}}|};
  let body = {|<main><h1>Bar</h1><p>Preise für deine Karte.</p></main>|} in
  put "index.html.tmpl"
    {|<!doctype html><html lang="de"><head><meta charset="utf-8"><title>{{.title}}</title></head><body><main><h1>{{.title}}</h1><p>{{.data.lead}}</p></main></body></html>|};
  put "output/index.html"
    ("<!doctype html><html lang=\"de\"><head><meta \
      charset=\"utf-8\"><title>Bar</title></head><body>" ^ body ^ "</body></html>");
  put ".claude/skills/lfm-design/SKILL.md" "Go lfm's copy.";
  put "notes.md" "The author's own notes.";
  let git args =
    ignore (Sys.command (Filename.quote_command "git" ([ "-C"; dir ] @ args) ^ " >/dev/null 2>&1"))
  in
  git [ "init"; "-q" ];
  git [ "add"; "-A" ];
  git [ "-c"; "user.email=t@t"; "-c"; "user.name=t"; "commit"; "-qm"; "go" ];
  git

let%test
    "a Go page: planned in place, proven against its output, written on a clean tree only, nothing \
     of Go lfm's left [budget 1500ms: a compile in memory and git]" =
  Lfm_testkit.with_temp_dir "migrate" (fun dir ->
      let git = go_page dir in
      match Plan.make dir with
      | Error _ -> false
      | Ok p ->
          let proof = prove p in
          let planned =
            Plan.errors p = 0
            && proof.ran && proof.findings = [] && proof.compared = 1
            && List.mem "index.html.tmpl" p.removes
            && List.mem ".claude/skills/lfm-design" p.removes
            && p.kept = [ "notes.md" ]
          in
          (* A change git could not undo stops the write. *)
          Out_channel.with_open_bin (dir / "notes.md") (fun oc -> output_string oc "changed");
          let refused =
            match apply p with Error m -> Text.contains m "uncommitted" | Ok () -> false
          in
          git [ "checkout"; "--"; "notes.md" ];
          planned && refused
          && apply p = Ok ()
          && Sys.file_exists (dir / "page.html")
          && (not (Sys.file_exists (dir / "index.html.tmpl")))
          && (not (Sys.file_exists (dir / ".claude")))
          && Sys.file_exists (dir / "notes.md")
          && not
               (List.exists (fun e -> String.starts_with ~prefix:".lfm-migrate" e) (Fs.entries dir)))

let%test "media compare by stem: lfm's size and hash suffixes, Go's widths" =
  media_name "/_assets/hof-breit-768-768-972bda9776.webp" = "hof-breit.webp"
  && media_name "assets/images/hof-breit-768.webp?v=2" = "hof-breit.webp"
  && media_name "seite-01.webp" = "seite.webp"

let%test
    "copies of a partial that differ in aria-current and relative links become one component \
     called with the page's path, proven against Go's output [budget 1500ms: a site compiled in \
     memory]" =
  Lfm_testkit.with_temp_dir "migrate-unify" (fun dir ->
      let put path text =
        Fs.mkdir_p (Filename.dirname (dir / path));
        Out_channel.with_open_bin (dir / path) (fun oc -> output_string oc text)
      in
      let nav ~here links =
        "<nav>"
        ^ String.concat " "
            (List.map
               (fun (href, label, target) ->
                 Printf.sprintf {|<a href="%s"%s>%s</a>|} href
                   (if target = here then {| aria-current="page"|} else "")
                   label)
               links)
        ^ "</nav>"
      in
      let project folder url here links =
        let d = if folder = "" then "" else folder ^ "/" in
        put (d ^ "lfm.json")
          (Printf.sprintf
             {|{"title": "%s", "description": "A page.", "url": "https://s.dev%s", "language": "en"}|}
             here url);
        put (d ^ "partials/header.html.tmpl") (nav ~here links);
        put (d ^ "index.html.tmpl")
          {|<!doctype html><html lang="en"><head><meta charset="utf-8"><title>{{.title}}</title></head><body>{{template "partials/header.html.tmpl" .}}<main><h1>{{.title}}</h1></main></body></html>|};
        put (d ^ "output/index.html")
          (Printf.sprintf
             {|<!doctype html><html lang="en"><head><meta charset="utf-8"><title>%s</title></head><body>%s<main><h1>%s</h1></main></body></html>|}
             here (nav ~here links) here)
      in
      project "home" "/" "Home"
        [ ("./", "Home", "Home"); ("kits/", "Kits", "Kits"); ("about/", "About", "About") ];
      project "kits" "/kits/" "Kits"
        [ ("../", "Home", "Home"); ("./", "Kits", "Kits"); ("../about/", "About", "About") ];
      project "about" "/about/" "About"
        [ ("../", "Home", "Home"); ("../kits/", "Kits", "Kits"); ("./", "About", "About") ];
      match Plan.make dir with
      | Error _ -> false
      | Ok p ->
          let proof = prove p in
          let written suffix =
            List.filter_map
              (fun (path, s) -> if Filename.check_suffix path suffix then Some s else None)
              p.writes
          in
          let header = written "header.html" in
          let pages = written "page.html" in
          (not
             (List.exists
                (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "migrate.variant")
                p.findings))
          && proof.ran && proof.findings = [] && proof.compared = 3
          && List.length header = 1
          && List.for_all (fun s -> Text.contains s "{% if current == \"/kits/\" %}") header
          && List.length pages = 3
          && List.for_all (fun s -> Text.contains s "header(current=page.path)") pages)

let%test "a file lfm serves from _assets/ under a path is the file the old page linked" =
  let href = normal_href ~origin_:"" in
  href "/kits/_assets/sample-0a1b2c3d4e.pdf" = href "./sample.pdf"
  && href "/_assets/badge-0a1b2c3d4e.png" = href "badge.png"
  && same ("a " ^ String.make 40 'x' ^ ".pdf") ("a " ^ String.make 50 'x' ^ ".pdf")
  && (not (same "a sample.pdf" "a other.pdf"))
  && not (same "a /a-long-page-address" "a /a-long-page-address-2")

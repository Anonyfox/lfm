(* Proof and writing (rewrite/migrate.md 5, 6). The plan's tree is staged in a temporary folder
   (lfm's files only, hard-linked where they exist), compiled in memory as lfm compile would, and
   each page's body compared with the old output/ of its Go project. Writing goes through a staging
   folder beside the project, then moves into place; nothing is left behind either way. *)
open Lfm_base

let ( / ) = Filename.concat
let rel_join a b = if a = "" then b else if b = "" then a else a ^ "/" ^ b
let inside ~dir path = dir = "" || path = dir || String.starts_with ~prefix:(dir ^ "/") path

(* ── The tree after migration, lfm's files only ── *)

(* Each file of the final tree: its path from the root and where its bytes are. *)
let final_tree (p : Plan.t) =
  let written = List.map (fun (path, bytes) -> (path, `Bytes bytes)) p.writes in
  let moved = List.map (fun (from, into) -> (into, `File (p.root / from))) p.moves in
  let in_place =
    List.concat_map
      (fun (pg : Plan.page) ->
        if pg.new_dir <> pg.old_dir then []
        else
          let abs = p.root / pg.old_dir in
          Fs.files_under abs ~enter:(fun r ->
              not
                (List.mem
                   (List.hd (String.split_on_char '/' r))
                   [ ".git"; "node_modules"; "output"; "distribution"; ".lfm" ]))
          |> List.filter_map (fun r ->
              let path = rel_join pg.old_dir r in
              let removed = List.exists (fun x -> inside ~dir:x path) p.removes in
              let kept = List.exists (fun k -> inside ~dir:k path) p.kept in
              let other_page =
                List.exists
                  (fun (q : Plan.page) ->
                    q.old_dir <> pg.old_dir && inside ~dir:q.old_dir path
                    && String.length q.old_dir > String.length pg.old_dir)
                  p.pages
              in
              if removed || kept || other_page || List.mem_assoc path written then None
              else Some (path, `File (abs / r))))
      p.pages
  in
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
  (* A relative href names a file, which lfm may rename. *)
  if String.contains v ':' || v = "" || v.[0] = '#' || v.[0] = '/' then v else media_name v

let landmarks =
  [ "header"; "nav"; "main"; "footer"; "h1"; "h2"; "h3"; "form"; "button"; "select"; "textarea" ]

(* A page body as a visitor meets it: words, links, media, controls and landmarks, in order. *)
let signature ~origin_ (nodes : Lfm_html.Html.node list) =
  let out = ref [] in
  let add t = out := t :: !out in
  let rec go = function
    | Lfm_html.Html.Text t ->
        List.iter
          (fun w -> if w <> "" then add ("w " ^ w))
          (String.split_on_char ' ' (Text.squash (Lfm_html.Html.unescape t)))
    | Lfm_html.Html.Element { name; attrs; children; _ } ->
        let attr k = Option.join (List.assoc_opt k attrs) |> Option.map Lfm_html.Html.unescape in
        if List.mem name [ "script"; "style"; "noscript"; "template"; "head" ] then ()
        else begin
          if List.mem name landmarks then add ("<" ^ name ^ ">");
          (match (name, attr "href") with
          | "a", Some h -> add ("a " ^ normal_href ~origin_ h)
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
  a = b
  || String.starts_with ~prefix:"m " a && String.starts_with ~prefix:"m " b
     && (a = "m *" || b = "m *")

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

type proof = { findings : Diagnostic.t list; compared : int; unverified : string list }

let prove (p : Plan.t) =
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
          let findings = ref [] and compared = ref 0 and unverified = ref [] in
          List.iter
            (fun (pg : Plan.page) ->
              let old_out = p.root / pg.old_dir / "output" / "index.html" in
              let new_path =
                if p.site then
                  let rel =
                    String.sub pg.new_dir (String.length p.site_dir)
                      (String.length pg.new_dir - String.length p.site_dir)
                  in
                  let rel =
                    if String.starts_with ~prefix:"/" rel then
                      String.sub rel 1 (String.length rel - 1)
                    else rel
                  in
                  if rel = "index" then "index.html" else rel ^ "/index.html"
                else "index.html"
              in
              let mtime f = try Some (Unix.stat f).st_mtime with Unix.Unix_error _ -> None in
              (* An output older than its template shows an earlier page: not evidence. *)
              let stale =
                match (mtime old_out, mtime (p.root / pg.old_dir / "index.html.tmpl")) with
                | Some o, Some t -> o < t
                | None, _ -> true
                | Some _, None -> false
              in
              (* A page whose Go project already has an error reported: its cause is named. *)
              let reported =
                List.exists
                  (fun (d : Diagnostic.t) ->
                    d.severity = Severity.Error
                    &&
                    match d.location with
                    | Some l -> inside ~dir:(p.root / pg.old_dir) l.file
                    | None -> false)
                  p.findings
              in
              if reported then ()
              else
                match (Fs.read old_out, output new_path) with
                | Some old_html, Some new_html when not stale -> (
                    incr compared;
                    match (parse old_html, parse new_html) with
                    | Some a, Some b -> (
                        let sa = signature ~origin_ a and sb = signature ~origin_ b in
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
                                  "Compare the two pages there; report the template to lfm if the \
                                   translation is wrong."
                              :: !findings)
                    | _ -> ())
                | _, None ->
                    (* Why it did not build: the build's errors in the page's folder, placed where the
                     migrated files will be. *)
                    let why =
                      List.filter_map
                        (fun (d : Diagnostic.t) ->
                          match d.location with
                          | Some l
                            when d.severity = Severity.Error
                                 && inside ~dir:(dir / pg.new_dir) l.file ->
                              let rel =
                                String.sub l.file
                                  (String.length dir + 1)
                                  (String.length l.file - String.length dir - 1)
                              in
                              Some
                                (Printf.sprintf "%s %s%s: %s" (Rule_id.to_string d.rule) rel
                                   (match l.at with
                                   | Some a -> Printf.sprintf ":%d" a.line
                                   | None -> "")
                                   d.message)
                          | _ -> None)
                        result.findings
                    in
                    findings :=
                      Rule.report Migrate_rules.render
                        ~at:(Diagnostic.file (p.root / pg.new_dir / "page.html"))
                        (Printf.sprintf "%s does not build in the migrated project%s" pg.path
                           (match why with [] -> "." | l -> ": " ^ String.concat "; " l))
                        ~fix:
                          "Change the Go project so the migrated page builds, then migrate again; \
                           report the template to lfm if the translation is wrong."
                      :: !findings
                | _ -> unverified := pg.path :: !unverified)
            p.pages;
          (* The build's own errors outside any page that come from the migration: the site's
             structure and config. *)
          let template_errors =
            List.filter
              (fun (d : Diagnostic.t) ->
                d.severity = Severity.Error
                && (match d.location with
                  | Some l ->
                      not
                        (List.exists
                           (fun (pg : Plan.page) -> inside ~dir:(dir / pg.new_dir) l.file)
                           p.pages)
                  | None -> true)
                && List.exists
                     (fun prefix -> String.starts_with ~prefix (Rule_id.to_string d.rule))
                     [ "template."; "component."; "site."; "page."; "config." ])
              result.findings
          in
          {
            findings = List.rev !findings @ template_errors;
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
      | Some "" -> Ok ()
      | Some _ ->
          Error
            "The git tree has changes: commit or stash them first, so git can undo the migration."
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

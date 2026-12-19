(* lfm fmt (section 7): the templates and config of a site or page in canonical form. Templates:
   every tag written one way, text and white space as they are (Lfm_tmpl.Canon); config: two-space
   JSON, keys in order (Json_src.canonical). Compile reports what fmt would change. *)
open Lfm_base
module D = Lfm_site.Discover

let page_files =
  [
    "page.html";
    "page.css";
    "page.js";
    "page.jsx";
    "page.ts";
    "page.tsx";
    "lfm.json";
    "deliverables/printable/printable.html";
    "deliverables/printable/printable.css";
  ]

(* Every template and config file of the pages a run covers, the site's root and components with
   them, in a stable order. *)
let candidates ?(compile = false) (project : D.project) =
  let of_page (p : D.page) =
    let files =
      if (not compile) || p.products = [] then page_files
      else
        List.concat_map
          (fun id ->
            match Lfm_deliver.Kind.of_id id with
            | Some Printable ->
                List.map (fun ext -> "deliverables/" ^ id ^ "/printable." ^ ext) [ "html"; "css" ]
            | _ -> [])
          p.products
    in
    List.map (Filename.concat p.dir) files
  in
  match project with
  | Standalone p -> of_page p
  | Site { root; pages; scope; components } ->
      (if
         (not compile)
         || List.exists (fun (p : D.page) -> p.products = [] && List.mem p.path scope) pages
       then
         Filename.concat root "lfm-root.json"
         :: List.concat_map
              (fun n ->
                List.map
                  (fun ext -> Filename.concat root (Printf.sprintf "_shared/%s/%s%s" n n ext))
                  [ ".html"; ".css"; ".js" ])
              components
       else [])
      @ List.concat_map of_page (List.filter (fun (p : D.page) -> List.mem p.path scope) pages)

(* A config file's profile overlays beside it: lfm.preview.json for lfm.json. *)
let overlays file =
  let stem = Filename.remove_extension (Filename.basename file) ^ "." in
  match Fs.list (Filename.dirname file) with
  | None -> []
  | Some entries ->
      List.filter_map
        (fun (e : Fs.entry) ->
          let n = e.name in
          if
            e.kind <> Fs.Dir
            && String.length n > String.length stem + 5
            && String.starts_with ~prefix:stem n && Filename.check_suffix n ".json"
            && Lfm_site.Discover.profile_name
                 (String.sub n (String.length stem) (String.length n - String.length stem - 5))
          then Some (Filename.concat (Filename.dirname file) n)
          else None)
        entries
      |> List.sort compare

let files project =
  List.concat_map
    (fun f -> if Filename.check_suffix f ".json" then f :: overlays f else [ f ])
    (candidates project)
  |> List.filter (fun f -> Sys.file_exists f && not (Sys.is_directory f))

let json f = Filename.check_suffix f ".json"

(* A file's canonical form, or why it has none (its findings). *)
let canonical file src =
  if json file then Json_src.canonical ~file src
  else
    match Lfm_tmpl.Canon.template ~file src with
    | Ok s -> Ok s
    | Error why ->
        Error
          [
            Rule.at Lfm_tmpl.Tmpl_rules.syntax file
              ("lfm fmt cannot format this template: "
              ^ if String.ends_with ~suffix:"." why then why else why ^ ".")
              ~fix:"Fix the template first; lfm compile shows where.";
          ]

(* Whether a file is canonical already: compile's question, answered without proofs. *)
let formatted file src =
  if json file then match Json_src.canonical ~file src with Ok s -> s = src | Error _ -> true
  else Lfm_tmpl.Canon.formatted src

type result = { changed : string list; unchanged : int; findings : Diagnostic.t list }

(* Rewrites every file of the project not in canonical form; one that cannot be formatted is left as
   it is, with its findings. *)
let run ?only project =
  let all = files project in
  let chosen, outside =
    match only with
    | None -> (all, [])
    | Some f when List.mem f all -> ([ f ], [])
    | Some f ->
        ( [],
          [
            Rule.at Base_rules.config_invalid f
              "lfm fmt formats the templates and config of pages; this is neither."
              ~fix:"Name a page's lfm.json, a template or a component, or a folder.";
          ] )
  in
  List.fold_left
    (fun r file ->
      match Fs.read file with
      | None ->
          {
            r with
            findings =
              Rule.at Base_rules.config_invalid file "The file cannot be read."
                ~fix:"Check its permissions."
              :: r.findings;
          }
      | Some src -> (
          match canonical file src with
          | Error ds -> { r with findings = List.rev_append ds r.findings }
          | Ok out when out = src -> { r with unchanged = r.unchanged + 1 }
          | Ok out -> (
              match Fs.write_atomic ~durable:true file out with
              | () -> { r with changed = file :: r.changed }
              | exception (Sys_error e | Unix.Unix_error (_, e, _)) ->
                  {
                    r with
                    findings =
                      Rule.at Compile_rules.failed file
                        ("The file cannot be written: " ^ e)
                        ~fix:"Check that it is writable."
                      :: r.findings;
                  })))
    { changed = []; unchanged = 0; findings = outside }
    chosen
  |> fun r -> { r with changed = List.rev r.changed; findings = List.rev r.findings }

(* What compile tells about formatting: each file fmt would change, one finding each, the same
   message so the report collapses them. *)
let known = Stage.create ()
let lists = Stage.create ()

let unformatted ?(par = Lfm_par.sequential) ?profile project =
  (* The configs this compile read: a profile's overlays with them. *)
  let files =
    Stage.get lists "" (project, profile) (fun () ->
        let l = candidates ~compile:true project in
        match profile with
        | None -> l
        | Some profile ->
            l
            @ List.filter_map
                (fun f -> if json f then Some (Project.overlay_file ~profile f) else None)
                l)
  in
  let checks = List.map (fun file -> (file, Stage.find known file ())) files in
  (* Only a batch of misses pays for waking the worker domains. *)
  let missing = List.fold_left (fun n (_, v) -> if Option.is_none v then n + 1 else n) 0 checks in
  let par = if missing < 2 then Lfm_par.sequential else par in
  Lfm_par.map ~light:true par
    (fun (file, answer) ->
      let checked =
        match answer with
        | Some v -> v
        | None -> Stage.compute known file () (fun () -> Option.map (formatted file) (Fs.read file))
      in
      match checked with
      | Some false ->
          Some
            (Rule.at Compile_rules.unformatted file "This file is not in lfm fmt's canonical form."
               ~fix:
                 "Run lfm fmt on the site or page; it changes only how tags and config are written.")
      | _ -> None)
    checks
  |> List.filter_map Fun.id

(* ── Tests ── *)

let%test
    "fmt rewrites what is not canonical, leaves what does not parse, and then has nothing to do" =
  Lfm_testkit.with_temp_dir "lfm-fmt" @@ fun root ->
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  w "lfm-root.json" {|{"url":"https://x.dev","language":"en","description":"A site."}|};
  w "_shared/card/card.html" "<b>{{title|upper}}</b>";
  w "a/lfm.json" {|{"title":"A"}|};
  w "a/page.html" "<h1>{{page.title}}</h1>{{ card(title='x') }}";
  w "b/lfm.json" "{\n  \"title\": \"B\"\n}\n";
  w "b/page.html" "<h1>{% if %}</h1>";
  match D.discover Project.fs root with
  | Error _ -> false
  | Ok project ->
      let before_b = Fs.read (Filename.concat root "b/page.html") in
      let rel (d : Diagnostic.t) =
        match d.location with
        | Some l ->
            String.sub l.file
              (String.length root + 1)
              (String.length l.file - String.length root - 1)
        | None -> ""
      in
      let flagged = List.sort compare (List.map rel (unformatted project)) in
      let r = run project in
      let again = run project in
      flagged = [ "_shared/card/card.html"; "a/lfm.json"; "a/page.html"; "lfm-root.json" ]
      && List.length r.changed = 4
      && List.length r.findings = 1
      && Fs.read (Filename.concat root "b/page.html") = before_b
      && Fs.read (Filename.concat root "a/page.html")
         = Some {|<h1>{{ page.title }}</h1>{{ card(title="x") }}|}
      && again.changed = []
      && unformatted project = []

let%test "one file formats alone, its printable included; a file fmt does not format is named" =
  Lfm_testkit.with_temp_dir "lfm-fmt-one" @@ fun root ->
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  let at rel = Filename.concat root rel in
  w "lfm.json" {|{"title":"A"}|};
  w "page.html" "<h1>{{page.title}}</h1>";
  w "deliverables/printable/printable.html" "<section><h1>{{printable.name|upper}}</h1></section>";
  w "research/human-voices.md" "# Human voices: A\n";
  match D.discover Project.fs root with
  | Error _ -> false
  | Ok project ->
      let config = run ~only:(at "lfm.json") project in
      let printable = run ~only:(at "deliverables/printable/printable.html") project in
      let other = run ~only:(at "research/human-voices.md") project in
      config.changed = [ at "lfm.json" ]
      && Fs.read (at "page.html") = Some "<h1>{{page.title}}</h1>"
      && printable.changed = [ at "deliverables/printable/printable.html" ]
      && other.changed = []
      && List.length other.findings = 1

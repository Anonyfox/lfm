(* lfm fmt (section 7): the templates and config of a site or page in canonical form. Templates:
   every tag written one way, text and white space as they are (Lfm_tmpl.Canon); config: two-space
   JSON, keys in order (Json_src.canonical). Compile reports what fmt would change. *)
open Lfm_base
module D = Lfm_site.Discover

let page_files =
  [ "page.html"; "page.css"; "page.js"; "page.jsx"; "page.ts"; "page.tsx"; "lfm.json" ]

(* Every template and config file of the pages a run covers, the site's root and components with
   them, in a stable order. *)
let files (project : D.project) =
  let exists f = Sys.file_exists f && not (Sys.is_directory f) in
  let of_page (p : D.page) = List.map (Filename.concat p.dir) page_files in
  List.filter exists
    (match project with
    | Standalone p -> of_page p
    | Site { root; pages; scope; components } ->
        Filename.concat root "lfm-root.json"
        :: List.concat_map
             (fun n ->
               List.map
                 (fun ext -> Filename.concat root (Printf.sprintf "_shared/%s/%s%s" n n ext))
                 [ ".html"; ".css"; ".js" ])
             components
        @ List.concat_map of_page (List.filter (fun (p : D.page) -> List.mem p.path scope) pages))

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
let run project =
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
              match Fs.write_atomic file out with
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
    { changed = []; unchanged = 0; findings = [] }
    (files project)
  |> fun r -> { r with changed = List.rev r.changed; findings = List.rev r.findings }

(* What compile tells about formatting: each file fmt would change, one finding each, the same
   message so the report collapses them. *)
let unformatted ?(par = Lfm_par.sequential) project =
  Lfm_par.map ~light:true par
    (fun file ->
      match Fs.read file with
      | Some src when not (formatted file src) ->
          Some
            (Rule.at Compile_rules.unformatted file "This file is not in lfm fmt's canonical form."
               ~fix:
                 "Run lfm fmt on the site or page; it changes only how tags and config are written.")
      | _ -> None)
    (files project)
  |> List.filter_map Fun.id

(* ── Tests ── *)

let%test "fmt rewrites what is not canonical, leaves what does not parse, and then has nothing to do" =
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
        | Some l -> String.sub l.file (String.length root + 1) (String.length l.file - String.length root - 1)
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
[@@ocamlformat "disable"]

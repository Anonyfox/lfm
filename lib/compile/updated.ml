(* A page's updated date (section 4): its sitemap lastmod and page.updated, set by the author, never
   derived. What lfm adds is a reminder: it keeps, per page, the day it last saw and a digest of
   the page's own words then, in .lfm/updated, and warns when the words moved on and the day did
   not. A lost record only skips a reminder; it never makes a date. *)
open Lfm_base
module Config = Lfm_site.Config
module Schema = Lfm_site.Schema

type entry = { day : string; digest : string }

let file root = Filename.concat root ".lfm/updated"

(* The record: one line per page, path, day and digest, tab-separated. A line that does not read
   is left out, as if never written. *)
let read root =
  let t = Hashtbl.create 16 in
  Option.iter
    (fun s ->
      List.iter
        (fun line ->
          match String.split_on_char '\t' line with
          | [ path; day; digest ] when Day.parse day <> None && String.length digest = 32 ->
              Hashtbl.replace t path { day; digest }
          | _ -> ())
        (String.split_on_char '\n' s))
    (Fs.read (file root));
  t

(* The record after a publish: [changes] replace the pages they name; [None] drops a page. *)
let save root changes =
  if changes <> [] then begin
    let t = read root in
    List.iter
      (fun (path, e) ->
        match e with Some e -> Hashtbl.replace t path e | None -> Hashtbl.remove t path)
      changes;
    let lines =
      Hashtbl.fold (fun path e acc -> String.concat "\t" [ path; e.day; e.digest ] :: acc) t []
      |> List.sort compare
    in
    let text = if lines = [] then "" else String.concat "\n" lines ^ "\n" in
    if Fs.read (file root) <> Some text then Fs.write_atomic (file root) text
  end

(* The day a config gives, when it is one; the schema reports anything else. *)
let day (c : Config.t) =
  match Config.get c [ Schema.Key.updated ] with
  | Some { value = String s; _ } when Day.parse s <> None -> Some s
  | _ -> None

(* lfm's own keys that tune checks and limits: changing them changes nothing a reader sees. *)
let tuning =
  [ Schema.Key.updated; "rules"; "budgets"; "intensity"; "copyBans"; "copyRequires"; "copyAllow" ]

let words = Stage.create ()

(* Markup as a reader meets it: a run of white space is one space, and none beside a tag, so
   reflowing or indenting the source moves nothing. *)
let squeeze src =
  let b = Buffer.create (String.length src) in
  let pending = ref false in
  String.iter
    (fun c ->
      if Text.is_space c then pending := true
      else begin
        if !pending && c <> '<' && Buffer.length b > 0 && Buffer.nth b (Buffer.length b - 1) <> '>'
        then Buffer.add_char b ' ';
        pending := false;
        Buffer.add_char b c
      end)
    src;
  Buffer.contents b

(* A page's own words: its template in canonical form (so lfm fmt moves nothing), its white space
   squeezed, and its own config's content keys. *)
let digest ~template (own : Config.t) =
  let config =
    match Config.to_json own with
    | `Assoc l -> Json.to_string (`Assoc (List.filter (fun (k, _) -> not (List.mem k tuning)) l))
    | j -> Json.to_string j
  in
  Stage.get words template config @@ fun () ->
  let src = Option.value ~default:"" (Fs.read template) in
  let canon =
    if Lfm_tmpl.Canon.formatted src then src
    else Result.value ~default:src (Lfm_tmpl.Canon.template ~file:template src)
  in
  Digest.to_hex (Digest.string (squeeze canon ^ "\000" ^ config))

type page = { path : string; template : string; own : Config.t }

let assess ?(remind = true) ~root ~today pages =
  let record = lazy (read root) and today_s = Day.to_string today in
  List.fold_left
    (fun (findings, changes) p ->
      match day p.own with
      | None -> (findings, if remind then (p.path, None) :: changes else changes)
      | Some d ->
          let at =
            Option.map
              (fun (c : Config.t) -> Config.location c.origin)
              (Config.get p.own [ Schema.Key.updated ])
          in
          if not remind then
            if d > today_s then
              ( Rule.report Base_rules.config_invalid ?at
                  (Printf.sprintf "updated is %s, after today (%s)." d today_s)
                  ~fix:"Set it to the day the page's content last changed: today at the latest."
                :: findings,
                changes )
            else (findings, changes)
          else if d > today_s then
            ( Rule.report Base_rules.config_invalid ?at
                (Printf.sprintf "updated is %s, after today (%s)." d today_s)
                ~fix:"Set it to the day the page's content last changed: today at the latest."
              :: findings,
              changes )
          else
            let now = digest ~template:p.template p.own in
            let seen = Hashtbl.find_opt (Lazy.force record) p.path in
            let findings =
              match seen with
              | Some e when e.day = d && e.digest <> now && d < today_s ->
                  Rule.report Compile_rules.updated ?at
                    (Printf.sprintf
                       "This page's own content changed since its updated date %s was set, so the \
                        sitemap still dates it %s."
                       d d)
                    ~fix:
                      (Printf.sprintf
                         "If readers would call the change significant (main text, structured \
                          data, links), set updated to %s."
                         today_s)
                  :: findings
              | _ -> findings
            in
            (* The record keeps the words seen when the day was set, and follows every edit made on
               that day itself. *)
            let keep =
              match seen with Some e when e.day = d && d < today_s -> Some e | _ -> None
            in
            ( findings,
              (p.path, Some (Option.value keep ~default:{ day = d; digest = now })) :: changes ))
    ([], []) pages
  |> fun (f, c) -> (List.rev f, List.rev c)

(* ── Tests ── *)

let%fixture day_of s = Option.get (Day.parse s)

let%fixture page root path json =
  let dir = Filename.concat root path in
  let template = Filename.concat dir "page.html" in
  Fs.write_atomic (Filename.concat dir "lfm.json") json;
  let own = Result.get_ok (Config.parse ~file:(Filename.concat dir "lfm.json") json) in
  { path = "/" ^ path; template; own }

let%fixture messages ds = List.map (fun (d : Diagnostic.t) -> d.message) ds

let%test "the reminder follows the page's own words, not formatting, tuning or a lost record" =
  Lfm_testkit.with_temp_dir "lfm-updated" @@ fun root ->
  let write path html = Fs.write_atomic (Filename.concat root (path ^ "/page.html")) html in
  let run ?(today = "2026-12-19") json =
    Stage.run ~scope:root ~ambient:(Stage.ambient ~date:today ~options:[]) @@ fun () ->
    let f, c = assess ~root ~today:(day_of today) [ page root "a" json ] in
    save root c;
    messages f
  in
  write "a" "<main><p>Old words.</p></main>\n";
  let dated = {|{"title":"A","updated":"2026-12-01"}|} in
  (* No record yet: nothing to remind of, and the record starts. *)
  run dated = []
  (* Tuning keys and formatting are not the page's words. *)
  && run {|{"title":"A","updated":"2026-12-01","rules":{"seo.updated":"warn"}}|} = []
  && (write "a" "<main>\n  <p>Old words.</p>\n</main>\n";
      run dated = [])
  && (write "a" "<main><p>New words.</p></main>\n";
      run dated
      = [
          "This page's own content changed since its updated date 2026-12-01 was set, so the \
           sitemap still dates it 2026-12-01.";
        ])
  (* It stays until the day moves; set to today, the record follows the day's later edits. *)
  && run dated <> []
  && run {|{"title":"A","updated":"2026-12-19"}|} = []
  && (write "a" "<main><p>Newer words.</p></main>\n";
      run {|{"title":"A","updated":"2026-12-19"}|} = [])
  && run ~today:"2026-12-20" {|{"title":"A","updated":"2026-12-19"}|} = []
  (* A lost record forgets, and never invents a date. *)
  && (write "a" "<main><p>Newest words.</p></main>\n";
      Sys.remove (file root);
      run ~today:"2026-12-20" {|{"title":"A","updated":"2026-12-19"}|} = [])
  && run ~today:"2026-12-20" {|{"title":"A","updated":"2026-12-21"}|}
     = [ "updated is 2026-12-21, after today (2026-12-20)." ]

let%test "squeezed markup keeps the words and their spaces, not the layout" =
  squeeze "<main>\n  <p>Old\n   words.</p>\n</main>\n" = "<main><p>Old words.</p></main>"
  && squeeze " a  b " = "a b"

let%test "the record keeps other pages, drops undated ones, and reads past a damaged line" =
  Lfm_testkit.with_temp_dir "lfm-updated" @@ fun root ->
  Fs.write_atomic (file root)
    ("/a\t2026-01-01\t" ^ String.make 32 'a' ^ "\nbroken line\n/b\t2026-01-02\t"
   ^ String.make 32 'b' ^ "\n");
  save root [ ("/a", None); ("/c", Some { day = "2026-01-03"; digest = String.make 32 'c' }) ];
  Fs.read (file root)
  = Some ("/b\t2026-01-02\t" ^ String.make 32 'b' ^ "\n/c\t2026-01-03\t" ^ String.make 32 'c' ^ "\n")

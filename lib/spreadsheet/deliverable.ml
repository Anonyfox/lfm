open Lfm_base
module W = Workbook
module R = Spreadsheet_rules
module C = Lfm_site.Config

type input = {
  dir : string;
  config : C.t option;
  config_file : string;
  offers : string list;
  offer : (int * string) option;
  taken : string -> bool;
  today : int;
  lang : string;
}

type file = {
  name : string;
  edition : W.edition;
  dataset : string;
  bytes : string;
  written : Xlsx.t;
}

type t = {
  name : string;
  plan : Plan.t option;
  workbook : W.t option;
  fills : (string * (string * Fill.t) list) list;
  buildable : bool;
  files : file list;
  formulas : int;
  linked : int;
  listing : Lfm_deliver.Shop_listing.t option;
  path : string option;
  output : (string * string) list;
  distribution : (string * string) list;
  findings : Diagnostic.t list;
}

let folder = "deliverables/spreadsheet"
let file = "workbook.json"
let slug name = Slug.make ~max:60 ~fallback:"spreadsheet" name

let copy_link raw =
  match Text.drop_prefix ~prefix:"https://docs.google.com/spreadsheets/d/" raw with
  | None -> None
  | Some rest ->
      let id =
        match String.index_opt rest '/' with Some i -> String.sub rest 0 i | None -> rest
      in
      let id_ok =
        String.length id >= 20
        && String.for_all
             (function 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '-' -> true | _ -> false)
             id
      in
      if id_ok && (String.length rest = String.length id || rest.[String.length id] = '/') then
        Some ("https://docs.google.com/spreadsheets/d/" ^ id ^ "/copy")
      else None

let native ?(par = Lfm_par.sequential) ~file ~today files =
  let at = Diagnostic.file file in
  (* Formualizer and libxml2 side by side, the schemas file by file. *)
  let found =
    Lfm_par.map ~heavy:true par
      (function
        | `Recalc -> List.map (fun x -> (`Compat, x)) (Verify.second_opinion ~today files)
        | `Schema f -> List.map (fun x -> (`Schema, x)) (Verify.schema [ f ]))
      (`Recalc :: List.map (fun f -> `Schema f) files)
  in
  List.map
    (function
      | `Compat, (name, m) ->
          Rule.report R.compat ~at
            (name ^ ": " ^ m)
            ~fix:
              "A formula one app computes differently breaks the template for its buyers: rewrite \
               it with the portable functions, or report it to lfm with the workbook."
      | `Schema, (name, m) ->
          Rule.report R.package ~at
            (name ^ ": " ^ m)
            ~fix:"This is lfm's own defect: report it to lfm with the workbook.")
    (List.concat found)

(* Download page words, by language. *)
let words lang =
  match String.sub lang 0 (min 2 (String.length lang)) with
  | "de" ->
      ( "Danke für deine Bestellung. Lade die Datei für deine Sprache herunter:",
        "Behalte diese Seite: Neue Versionen erscheinen unter derselben Adresse.",
        "Öffnen in Excel, Google Sheets, Numbers oder LibreOffice.",
        "Mit Beispieldaten ausgefüllt, zum Ausprobieren." )
  | "fr" ->
      ( "Merci pour votre commande. Téléchargez le fichier de votre langue :",
        "Gardez cette page : les mises à jour paraissent à la même adresse.",
        "S'ouvre dans Excel, Google Sheets, Numbers ou LibreOffice.",
        "Rempli d'un exemple, pour essayer." )
  | "es" ->
      ( "Gracias por tu pedido. Descarga el archivo de tu idioma:",
        "Guarda esta página: las nuevas versiones aparecen en la misma dirección.",
        "Se abre en Excel, Google Sheets, Numbers o LibreOffice.",
        "Con datos de ejemplo, para probarlo." )
  | _ ->
      ( "Thank you for your order. Download the file in your language:",
        "Keep this page: updated versions appear here at the same address.",
        "Opens in Excel, Google Sheets, Numbers or LibreOffice.",
        "Filled with an example, to try it out." )

let make_fresh ?(par = Lfm_par.sequential) ?verify (i : input) =
  let findings = ref [] in
  let add d = findings := d :: !findings in
  let workbook_file = Filename.concat i.dir file in
  let concept_file = Filename.concat i.dir Plan.file in
  let get k = Option.bind i.config (fun c -> C.get c [ k ]) in
  let str k = match get k with Some { value = String s; _ } -> Some s | _ -> None in
  let at_key k =
    match (get k, i.config) with
    | Some v, _ -> C.location v.origin
    | None, Some c -> C.location c.origin
    | None, None -> Diagnostic.file ~line:1 i.config_file
  in
  (* ── lfm.json ── *)
  let sell = match str "sell" with Some (("shops" | "bundle") as s) -> s | _ -> "page" in
  let path =
    match i.config with
    | None ->
        add
          (Rule.report R.config
             ~at:(Diagnostic.file ~line:1 i.config_file)
             "deliverables/spreadsheet exists, but lfm.json has no deliverables.spreadsheet."
             ~fix:
               (Printf.sprintf
                  {|Add "deliverables": {"spreadsheet": {"path": "%s"}} to lfm.json; lfm help config lists the keys.|}
                  (Lfm_deliver.Path.fresh ())));
        None
    | Some _ when sell <> "page" -> None
    | Some _ -> (
        let bad message =
          add
            (Rule.report R.config ~at:(at_key "path") message
               ~fix:
                 (Printf.sprintf
                    "Set deliverables.spreadsheet.path to \"%s\", and point the checkout's success \
                     URL at it. Anyone who knows the path can download the files."
                    (Lfm_deliver.Path.fresh ())));
          None
        in
        match str "path" with
        | None -> bad "The spreadsheet sells on its page but deliverables.spreadsheet has no path."
        | Some p when not (Lfm_deliver.Path.valid p) ->
            bad
              (Printf.sprintf
                 "deliverables.spreadsheet.path %s is not an unguessable folder name of at least \
                  %d lowercase letters, digits or single hyphens."
                 (Text.quote p) Lfm_deliver.Path.min_length)
        | Some p when i.taken p ->
            bad
              (Printf.sprintf
                 "deliverables.spreadsheet.path %s is already a page or folder of the site."
                 (Text.quote p))
        | Some p -> Some p)
  in
  (match str "offer" with
  | Some o when not (List.mem o i.offers) ->
      add
        (Rule.report R.config ~at:(at_key "offer")
           (Printf.sprintf "deliverables.spreadsheet.offer %s names no offer in offers."
              (Text.quote o))
           ~fix:"Use the key of the offer that sells the spreadsheet.")
  | _ -> ());
  (* ── concept.md ── *)
  let plan =
    Option.map
      (fun text ->
        let p, problems = Plan.read text in
        List.iter (fun (line, m, fix) -> add (Rule.at R.concept concept_file ~line m ~fix)) problems;
        p)
      (Fs.read concept_file)
  in
  let name = match plan with Some p -> p.name | None -> "" in
  let accent = match plan with Some p -> p.accent | None -> "" in
  (* ── workbook.json ── *)
  let none =
    {
      name;
      plan;
      workbook = None;
      fills = [];
      buildable = false;
      files = [];
      formulas = 0;
      linked = 0;
      listing = None;
      path;
      output = [];
      distribution = [];
      findings = [];
    }
  in
  let finish t = { t with findings = List.rev !findings } in
  match Fs.read workbook_file with
  | None ->
      add
        (Rule.at R.workbook workbook_file "deliverables/spreadsheet has no workbook.json."
           ~fix:
             "Write workbook.json: editions, sheets and datasets, as the lfm-spreadsheet skill \
              shows.");
      finish none
  | Some source -> (
      let root = ref None in
      let report rule ?severity path message fix =
        add (Rule.report rule ?severity ~at:(W.locate ~file:workbook_file !root path) message ~fix)
      in
      match W.read source with
      | Error (ps, r) ->
          root := r;
          List.iter (fun (p : W.problem) -> report R.workbook p.path p.message p.fix) ps;
          finish none
      | Ok (w, r) -> (
          root := Some r;
          match W.validate w with
          | _ :: _ as ps ->
              List.iter (fun (p : W.problem) -> report R.workbook p.path p.message p.fix) ps;
              finish { none with workbook = Some w }
          | [] ->
              Option.iter
                (fun p ->
                  List.iter
                    (fun (line, m, fix) -> add (Rule.at R.concept concept_file ~line m ~fix))
                    (Plan.check_tabs p (List.map (fun (s : W.sheet) -> s.key) w.sheets)))
                plan;
              let datasets =
                W.empty
                :: List.sort compare (List.filter (( <> ) W.empty) (List.map fst w.datasets))
              in
              let seen = Hashtbl.create 32 in
              let once k =
                if Hashtbl.mem seen k then false
                else (
                  Hashtbl.replace seen k ();
                  true)
              in
              let buildable = ref true in
              (* Each edition laid out and computed with every dataset on its own domain; the
                 findings are reported afterwards, in order. *)
              let laid =
                List.map (fun (e : W.edition) -> (e, Layout.make ~now:i.today w e)) w.editions
              in
              let filled =
                Lfm_par.map ~heavy:true par
                  (fun (ed, d) ->
                    let f, found = Fill.fill ed w d in
                    let computed =
                      Fill.compute f (Option.value ~default:[] (List.assoc_opt d w.expect))
                    in
                    (d, f, found, computed))
                  (List.concat_map
                     (fun (_, (ed, problems)) ->
                       if problems <> [] then [] else List.map (fun d -> (ed, d)) datasets)
                     laid)
              in
              let computed =
                List.map
                  (fun ((e : W.edition), ((ed : Layout.t), problems)) ->
                    ( e,
                      ed,
                      problems,
                      List.filter (fun (_, (f : Fill.t), _, _) -> f.layout == ed) filled ))
                  laid
              in
              let editions =
                List.map
                  (fun ((e : W.edition), ed, problems, fills) ->
                    List.iter
                      (fun (p : W.problem) ->
                        buildable := false;
                        if once (p.path ^ p.message) then report R.workbook p.path p.message p.fix)
                      problems;
                    List.iter
                      (fun (_, _, found, computed) ->
                        List.iter
                          (fun (p : W.problem) ->
                            buildable := false;
                            if once (p.path ^ p.message) then
                              report R.workbook p.path p.message p.fix)
                          found;
                        List.iter
                          (fun (p : W.problem) ->
                            buildable := false;
                            if once p.message then
                              report R.formulas p.path (p.message ^ " (" ^ e.key ^ ")") p.fix)
                          computed)
                      fills;
                    (e, ed, List.map (fun (d, f, _, _) -> (d, f)) fills))
                  computed
              in
              let formulas =
                match editions with (_, ed, _) :: _ -> Layout.formula_count ed | [] -> 0
              in
              (* ── Google Sheets masters ── *)
              let sheets_cfg =
                match get "sheets" with
                | Some { value = Object m; _ } ->
                    List.filter_map
                      (fun (k, (mem : C.member)) ->
                        match mem.v.value with String s -> Some (k, s) | _ -> None)
                      m
                | _ -> []
              in
              let has_example = List.mem_assoc W.example w.datasets in
              let linked = ref 0 in
              let file_name (e : W.edition) example =
                slug name ^ "-" ^ e.key ^ (if example then "-example" else "") ^ ".xlsx"
              in
              if i.config <> None then
                List.iter
                  (fun (e : W.edition) ->
                    List.iter
                      (fun (key, example) ->
                        match List.assoc_opt key sheets_cfg with
                        | None ->
                            add
                              (Rule.report R.sheets ~at:(at_key "sheets")
                                 (Printf.sprintf "No Google Sheets master is linked for %s." key)
                                 ~fix:
                                   (Printf.sprintf
                                      {|Upload %s to Google Drive, open it with Google Sheets (File > Save as Google Sheets), share it as "anyone with the link: viewer", and add "sheets": {"%s": "<its address>"} to deliverables.spreadsheet. Buyers get a copy link to it.|}
                                      (file_name e example) key))
                        | Some link when copy_link link = None ->
                            add
                              (Rule.report R.sheets ~at:(at_key "sheets")
                                 (Printf.sprintf "The %s link is not a Google Sheets document: %s"
                                    key link)
                                 ~fix:
                                   "Paste the address of the Google Sheet itself, \
                                    https://docs.google.com/spreadsheets/d/…")
                        | Some _ -> incr linked)
                      ((e.key, false)
                      :: (if has_example then [ (e.key ^ "-example", true) ] else [])))
                  w.editions;
              (* ── listing.md ── *)
              let listing_file = Filename.concat i.dir Lfm_deliver.Shop_listing.file in
              let listing =
                Option.map
                  (fun text ->
                    let l, fs =
                      Lfm_deliver.Shop_listing.check ~lang:i.lang ~file:listing_file ~offer:i.offer
                        text
                    in
                    List.iter
                      (fun (d : Diagnostic.t) ->
                        add { d with rule = Rule.id R.listing; severity = Rule.severity R.listing })
                      fs;
                    l)
                  (Fs.read listing_file)
              in
              let fills = List.map (fun ((e : W.edition), _, fills) -> (e.key, fills)) editions in
              let t =
                {
                  none with
                  workbook = Some w;
                  fills;
                  buildable = !buildable;
                  formulas;
                  linked = !linked;
                  listing;
                }
              in
              if not !buildable then finish t
              else
                (* ── The files, re-read and tried ── *)
                let pal = Xlsx.palette accent in
                let created = (if w.today <> "" then w.today else "2026-01-01") ^ "T00:00:00Z" in
                (* Every file written, zipped and re-read on its own domain, and the use checks
                   beside them on a book of their own (a book belongs to one domain). *)
                let jobs =
                  List.concat_map
                    (fun ((e : W.edition), _, fills) ->
                      List.filter_map
                        (fun (d, example) ->
                          Option.map (fun f -> `File (e, d, example, f)) (List.assoc_opt d fills))
                        ((W.empty, false) :: (if has_example then [ (W.example, true) ] else [])))
                    editions
                  @ [ `Use None; `Use (Some (0, 3)); `Use (Some (1, 3)); `Use (Some (2, 3)) ]
                in
                let results =
                  Lfm_par.map ~heavy:true par
                    (function
                      | `File ((e : W.edition), d, example, f) ->
                          let written = Xlsx.write ~created pal f in
                          `File
                            ( {
                                name = file_name e example;
                                edition = e;
                                dataset = d;
                                bytes = Xlsx.zip written;
                                written;
                              },
                              Package.check written.parts )
                      | `Use slice -> (
                          match editions with
                          | (_, ed, _) :: _ ->
                              let d = if has_example then W.example else W.empty in
                              let f = fst (Fill.fill ed w d) in
                              `Use
                                (match slice with
                                | None -> Use.static f
                                | Some slice -> Use.wrong_input ~slice f)
                          | [] -> `Use []))
                    jobs
                in
                let files =
                  List.filter_map (function `File (f, _) -> Some f | `Use _ -> None) results
                in
                List.iter
                  (function
                    | `File ((f : file), problems) ->
                        List.iter
                          (fun m ->
                            if once ("package " ^ m) then
                              add
                                (Rule.report R.package ~at:(Diagnostic.file workbook_file)
                                   (f.name ^ ": " ^ m)
                                   ~fix:
                                     "This is lfm's own defect: report it to lfm with the workbook."))
                          problems
                    | `Use found ->
                        List.iter
                          (fun (u : Use.finding) ->
                            report R.use
                              ?severity:(if u.warning then Some Severity.Warning else None)
                              u.path u.message u.fix)
                          found)
                  results;
                let today = match editions with (_, ed, _) :: _ -> ed.today | [] -> i.today in
                let verify =
                  match verify with Some v -> v | None -> native ~par ~file:workbook_file
                in
                List.iter add
                  (verify ~today
                     (List.map
                        (fun (f : file) ->
                          { Verify.name = f.name; bytes = f.bytes; written = f.written })
                        files));
                (* ── Where they go ── *)
                let output, distribution =
                  match (sell, path) with
                  | "page", Some p ->
                      let thanks, keep, note, example_note = words i.lang in
                      let page =
                        Lfm_deliver.Download.html
                          {
                            lang = i.lang;
                            heading = ("Download: " ^ if name = "" then "Spreadsheet" else name);
                            title = (if name = "" then "Spreadsheet" else name);
                            subtitle =
                              (match str "version" with Some v -> "Version " ^ v | None -> "");
                            thanks;
                            files =
                              List.map
                                (fun (f : file) ->
                                  {
                                    Lfm_deliver.Download.name = f.name;
                                    label =
                                      ("Excel "
                                      ^ String.uppercase_ascii f.edition.key
                                      ^ if f.dataset = W.example then " example" else "");
                                    note = (if f.dataset = W.example then example_note else note);
                                    size = String.length f.bytes;
                                  })
                                files;
                            keep;
                          }
                      in
                      ( (p ^ "/index.html", page)
                        :: List.map (fun (f : file) -> (p ^ "/" ^ f.name, f.bytes)) files,
                        [] )
                  | "shops", _ -> ([], List.map (fun (f : file) -> (f.name, f.bytes)) files)
                  | _ -> ([], [])
                in
                finish { t with files; output; distribution }))

(* What a spreadsheet is made from, as one digest: its folder's files, its config and the day. *)
let key (i : input) =
  let files =
    List.map
      (fun rel ->
        (rel, try Some (Digest.file (Filename.concat i.dir rel)) with Sys_error _ -> None))
      (try Fs.files_under i.dir with _ -> [])
  in
  Digest.string
    (Marshal.to_string
       ( i.dir,
         Option.map (fun c -> Json.to_string (C.to_json c)) i.config,
         i.config_file,
         i.offers,
         i.offer,
         i.today,
         i.lang,
         files )
       [])

(* Each spreadsheet's last result in this process, by folder: an unchanged workbook answers at once
   in lfm dev and the agent's hook. The path check depends on the site, so it runs again. *)
let memo : (string, Digest.t * t) Hashtbl.t = Hashtbl.create 8
let memo_lock = Mutex.create ()

let make ?par ?verify (i : input) =
  match verify with
  | Some _ -> make_fresh ?par ?verify i
  | None -> (
      let k = key i in
      match Mutex.protect memo_lock (fun () -> Hashtbl.find_opt memo i.dir) with
      | Some (k', t) when k' = k && match t.path with Some p -> not (i.taken p) | None -> true ->
          t
      | _ ->
          let t = make_fresh ?par i in
          Mutex.protect memo_lock (fun () -> Hashtbl.replace memo i.dir (k, t));
          t)

(* ── Tests ── *)

let%fixture run ?verify ?(config = {|{"path": "s7m2x9q4w8e3r6t5y1u0", "sheets": {}}|})
    ?(edit = fun _ s -> s) set =
  Lfm_testkit.with_temp_dir "spreadsheet" (fun root ->
      let dir = Filename.concat root folder in
      Fs.mkdir_p dir;
      List.iter
        (fun f ->
          match Fs.read (Filename.concat ("testdata/" ^ set) f) with
          | Some s -> Fs.write_atomic (Filename.concat dir f) (edit f s)
          | None -> ())
        [ file; Plan.file ];
      let config = Result.to_option (C.parse ~file:"lfm.json" config) in
      make_fresh ?verify
        {
          dir;
          config;
          config_file = "lfm.json";
          offers = [];
          offer = None;
          taken = (fun _ -> false);
          today = 46000;
          lang = "en";
        })

let%fixture show ds =
  String.concat "\n"
    (List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule ^ " " ^ d.message) ds)

let%test
    "the budget checks, computes and builds [budget 2000ms: four workbooks written, checked twice \
     by native engines]" =
  let t = run "budget" in
  prerr_endline (show t.findings);
  List.length t.files = 4

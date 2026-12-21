open Lfm_base
module W = Workbook
module R = Spreadsheet_rules

type input = Lfm_deliver.Context.input

(* Today as a date serial. *)
let serial (i : input) = (i.today :> int) + Serial.of_date 1970 1 1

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
  previews : (string * string) list;
  guides : Start.guide list;
  images : (string * Pictures.image list) list;
  path : string option;
  settings : Lfm_deliver.Settings.t;
  goods : Lfm_deliver.Goods.t option;
  distribution : (string * string) list;
  findings : Diagnostic.t list;
}

let folder = "deliverables/spreadsheet"
let file = "workbook.json"
let slug name = Slug.make ~max:60 ~fallback:"spreadsheet" name

(* What a buyer reads in each language's workbook names no AI and hedges nothing: deliver.meta at
   the JSON path of the text, once per place however many languages share it. *)
let meta ~file ~name root (w : W.t) =
  let locate = W.locate ~file root in
  let seen = Hashtbl.create 8 in
  List.concat_map
    (fun lang ->
      List.filter
        (fun (d : Diagnostic.t) ->
          (not (Hashtbl.mem seen d.location))
          &&
          (Hashtbl.replace seen d.location ();
           true))
        (Lfm_deliver.Meta.findings ~lang
           ~about_ai:(Lfm_lang.Leak.names_ai ~lang name)
           ~what:"The workbook"
           (List.map (fun (path, t) -> (locate path, t)) (W.texts w lang))))
    (List.sort_uniq compare (List.map (fun (e : W.edition) -> e.language) w.editions))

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

let make_fresh ?(par = Lfm_par.sequential) ?verify (i : input) =
  (* The files are validated against the xlsx schemas: their compile runs beside the work until
     then. *)
  if verify = None then Lfm_native.Xsd.prepare Xlsx;
  let findings = ref [] in
  let add d = findings := d :: !findings in
  let workbook_file = Filename.concat i.dir file in
  let concept_file = Filename.concat i.dir Plan.file in
  let get = Lfm_deliver.Settings.value i and str = Lfm_deliver.Settings.string i in
  let at_key = Lfm_deliver.Settings.at i in
  (* ── lfm.json ── *)
  let settings, problems = Lfm_deliver.Settings.read ~kind:"spreadsheet" ~config:R.config i in
  List.iter add problems;
  (* deliverables.spreadsheet.language names the buyer's language; the page's otherwise. *)
  let i = { i with lang = settings.lang } in
  let sell = settings.sell and path = settings.path in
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
      previews = [];
      guides = [];
      images = [];
      path;
      settings;
      goods = None;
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
      let report rule path message fix =
        add (Rule.report rule ~at:(W.locate ~file:workbook_file !root path) message ~fix)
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
                List.map (fun (e : W.edition) -> (e, Layout.make ~now:(serial i) w e)) w.editions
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
              let sheets_cfg, problems =
                Lfm_deliver.Settings.masters ~key:"sheets" ~app:Sheets ~rule:R.sheets i
              in
              List.iter add problems;
              (* Keys with any value: one that is not a Sheets link is reported as that. *)
              let written =
                match get "sheets" with Some { value = Object m; _ } -> List.map fst m | _ -> []
              in
              let has_example = List.mem_assoc W.example w.datasets in
              let linked = ref 0 in
              (* Each edition's files carry its own product name, in its language (the start
                 guide's), and its key, so no two editions' names meet. *)
              let edition_slug (e : W.edition) =
                match List.find_opt (fun ((x : W.edition), _, _) -> x.key = e.key) editions with
                | Some (_, ed, _) -> Start.slug ~name ed
                | None -> slug name
              in
              let file_name (e : W.edition) example =
                edition_slug e ^ "-" ^ e.key ^ (if example then "-example" else "") ^ ".xlsx"
              in
              if i.config <> None then
                List.iter
                  (fun (e : W.edition) ->
                    List.iter
                      (fun (key, example) ->
                        match List.assoc_opt key sheets_cfg with
                        | None when List.mem key written -> ()
                        | None ->
                            add
                              (Rule.report R.sheets ~at:(at_key "sheets")
                                 (Printf.sprintf "No Google Sheets master is linked for %s." key)
                                 ~fix:
                                   (Printf.sprintf
                                      {|Upload %s to Google Drive, open it with Google Sheets (File > Save as Google Sheets), share it as "anyone with the link: viewer", and add "sheets": {"%s": "<its address>"} to deliverables.spreadsheet. Buyers get a copy link to it.|}
                                      (file_name e example) key))
                        | Some _ -> incr linked)
                      ((e.key, false)
                      :: (if has_example then [ (e.key ^ "-example", true) ] else [])))
                  w.editions;
              (* ── listing.md, and listing.<lang>.md for each other language the editions are in ── *)
              let module SL = Lfm_deliver.Shop_listing in
              let langs =
                List.fold_left
                  (fun acc (e : W.edition) ->
                    let l = Lang_tag.primary e.language in
                    if List.mem l acc then acc else acc @ [ l ])
                  [] w.editions
              in
              let listing, listings, problems =
                SL.read_all ?copy:i.copy ~dir:i.dir ~kind:"spreadsheet" ~lang:i.lang ~langs
                  ~shops:(sell = Shops) ~offer:i.offer ()
              in
              List.iter add problems;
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
                (* Every file written on its own domain, and the use checks beside them on a book
                   of their own (a book belongs to one domain); then each file zipped and re-read
                   for the package checks side by side, so the longest path is one file's writing
                   and its slower half. *)
                let jobs =
                  List.concat_map
                    (fun ((e : W.edition), _, fills) ->
                      List.filter_map
                        (fun (d, example) ->
                          Option.map (fun f -> `File (e, d, example, f)) (List.assoc_opt d fills))
                        ((W.empty, false) :: (if has_example then [ (W.example, true) ] else [])))
                    editions
                  @ [ `Use ]
                in
                let results =
                  Lfm_par.map ~heavy:true par
                    (function
                      | `File ((e : W.edition), d, example, f) ->
                          `File (e, d, example, Xlsx.write ~created pal f)
                      | `Use -> (
                          match editions with
                          | (_, ed, _) :: _ ->
                              let d = if has_example then W.example else W.empty in
                              `Use (Use.check (fst (Fill.fill ed w d)))
                          | [] -> `Use []))
                    jobs
                in
                let written =
                  List.filter_map (function `File x -> Some x | `Use _ -> None) results
                in
                let packed =
                  Lfm_par.map ~heavy:true par
                    (function
                      | `Zip (x : Xlsx.t) -> `Bytes (Xlsx.zip x)
                      | `Check (x : Xlsx.t) -> `Problems (Package.check x.parts))
                    (List.concat_map (fun (_, _, _, x) -> [ `Zip x; `Check x ]) written)
                in
                let rec pair = function
                  | ( ((e : W.edition), d, example, written) :: rest,
                      `Bytes bytes :: `Problems p :: more ) ->
                      ({ name = file_name e example; edition = e; dataset = d; bytes; written }, p)
                      :: pair (rest, more)
                  | _ -> []
                in
                let checked = pair (written, packed) in
                let files = List.map fst checked in
                List.iter
                  (fun ((f : file), problems) ->
                    List.iter
                      (fun m ->
                        if once ("package " ^ m) then
                          add
                            (Rule.report R.package ~at:(Diagnostic.file workbook_file)
                               (f.name ^ ": " ^ m)
                               ~fix:"This is lfm's own defect: report it to lfm with the workbook."))
                      problems)
                  checked;
                List.iter
                  (function
                    | `Use found ->
                        List.iter
                          (fun (u : Use.finding) -> report R.use u.path u.message u.fix)
                          found
                    | `File _ -> ())
                  results;
                let today = match editions with (_, ed, _) :: _ -> ed.today | [] -> serial i in
                let verify =
                  match verify with Some v -> v | None -> native ~par ~file:workbook_file
                in
                (* ── What buyers and shops see besides the files ── *)
                let version = Option.value (str "version") ~default:"" in
                let blank = List.map (fun ((_ : W.edition), (ed : Layout.t), _) -> ed) editions in
                let guide_in =
                  {
                    Start.name;
                    seller = Option.value i.seller ~default:"";
                    version;
                    sheets = sheets_cfg;
                    palette = pal;
                  }
                in
                (* The start guide reads only the editions' layouts: it is printed while the files
                   are verified, which mostly waits for the schemas' compile. *)
                let verified, printed =
                  Lfm_par.both par
                    (fun () ->
                      verify ~today
                        (List.map
                           (fun (f : file) ->
                             { Verify.name = f.name; bytes = f.bytes; written = f.written })
                           files))
                    (fun () -> Start.print ~par ~dir:i.dir guide_in blank)
                in
                List.iter add verified;
                List.iter add (meta ~file:workbook_file ~name !root w);
                let guides =
                  match printed with
                  | Ok g -> g
                  | Error why ->
                      add
                        (Rule.report R.guide ~at:(Diagnostic.file workbook_file)
                           ("lfm could not print the start guide: " ^ why ^ ".")
                           ~fix:"Report it to lfm with the workbook: this is lfm's fault.");
                      []
                in
                let previews =
                  List.concat_map
                    (fun ((e : W.edition), _, fills) ->
                      List.filter_map
                        (fun (d, suffix) ->
                          Option.map
                            (fun f ->
                              ( e.key ^ suffix ^ ".html",
                                Preview.page
                                  ~title:
                                    ((if name = "" then "Spreadsheet" else name)
                                    ^ " \xc2\xb7 " ^ String.uppercase_ascii e.key ^ suffix)
                                  pal f ))
                            (List.assoc_opt d fills))
                        [ (W.empty, ""); (W.example, "-example") ])
                    editions
                in
                let downloads =
                  List.concat_map
                    (fun (e : W.edition) ->
                      List.filter_map
                        (fun (f : file) ->
                          if f.edition.key <> e.key then None
                          else
                            Some
                              {
                                Sell.name = f.name;
                                edition = e;
                                kind = (if f.dataset = W.example then Example else Blank);
                                bytes = f.bytes;
                              })
                        files
                      @ List.filter_map
                          (fun (g : Start.guide) ->
                            if g.edition.key <> e.key then None
                            else
                              Some { Sell.name = g.file; edition = e; kind = Start; bytes = g.pdf })
                          guides)
                    w.editions
                in
                (* One shop package per language the editions are in: its own listing, start
                   guides, facts, and listing images from its first edition's example. *)
                let groups =
                  List.map
                    (fun lang ->
                      ( lang,
                        List.filter
                          (fun (e : W.edition) -> Lang_tag.primary e.language = lang)
                          w.editions ))
                    langs
                in
                let paint =
                 fun (lang, eds) ->
                  match eds with
                  | [] -> None
                  | (first : W.edition) :: _ -> (
                      let ef = Option.value ~default:[] (List.assoc_opt first.key fills) in
                      let f =
                        match List.assoc_opt W.example ef with
                        | Some f -> Some f
                        | None -> List.assoc_opt W.empty ef
                      in
                      match f with
                      | None -> None
                      | Some f -> (
                          match
                            Pictures.paint
                              (Pictures.plan ~cover:w.cover ~title:(Start.product ~name f.layout)
                                 ~palette:pal ~formulas ~editions:eds f)
                          with
                          | Ok images -> Some (lang, images)
                          | Error why ->
                              add
                                (Rule.report R.guide ~at:(Diagnostic.file workbook_file)
                                   ("lfm could not paint the listing images: " ^ why ^ ".")
                                   ~fix:"Report it to lfm with the workbook: this is lfm's fault.");
                              None))
                in
                let main =
                  match List.assoc_opt (Lang_tag.primary i.lang) groups with
                  | Some _ -> Lang_tag.primary i.lang
                  | None -> ( match groups with (l, _) :: _ -> l | [] -> i.lang)
                in
                (* Every language's images in shops; in a bundle sold there, the main one's. *)
                let images =
                  if sell = Shops then List.filter_map paint groups
                  else if i.pictured then
                    List.filter_map paint (List.filter (fun (l, _) -> l = main) groups)
                  else []
                in
                let goods =
                  let eds = Option.value ~default:[] (List.assoc_opt main groups) in
                  Sell.goods ~lang:i.lang ~name ~version
                    ~byline:(Option.value ~default:"" i.seller)
                    ~facts:
                      (match
                         List.find_opt
                           (fun ((e : W.edition), _, _) ->
                             match eds with x :: _ -> x.key = e.key | [] -> false)
                           editions
                       with
                      | Some (_, ed, _) -> Sell.facts ~lang:main ~formulas eds ed
                      | None -> [])
                    ~cover:(fun () ->
                      let shown =
                        match List.assoc_opt main images with
                        | Some l -> Some l
                        | None -> Option.map snd (paint (main, eds))
                      in
                      match shown with
                      | Some (first :: _) ->
                          Some { Lfm_deliver.Goods.image = first.jpeg; ratio = 4. /. 3. }
                      | _ -> None)
                    ~images:(Option.value ~default:[] (List.assoc_opt main images))
                    ~sheets:sheets_cfg
                    ~prose:
                      (Start.prose ~locate:(W.locate ~file:workbook_file !root) w guide_in blank)
                    w.editions downloads
                in
                (* ── Where they go ── *)
                let distribution =
                  match sell with
                  | Shops ->
                      let several = List.length groups > 1 in
                      List.concat_map
                        (fun (lang, (eds : W.edition list)) ->
                          (* The facts and the product's name in the language's own words. *)
                          let facts, name =
                            match
                              List.find_opt
                                (fun ((e : W.edition), _, _) ->
                                  match eds with x :: _ -> x.key = e.key | [] -> false)
                                editions
                            with
                            | Some (_, ed, _) ->
                                ( Sell.facts ~lang ~formulas eds ed,
                                  if several then Start.title guide_in ed else name )
                            | None -> ([], name)
                          in
                          let file, listing =
                            Option.value (List.assoc_opt lang listings)
                              ~default:(Filename.concat i.dir SL.file, listing)
                          in
                          let out, refused =
                            Sell.package ~file ~slug:edition_slug ~name ~listing ~facts
                              ~images:(Option.value ~default:[] (List.assoc_opt lang images))
                              ~sheets:sheets_cfg eds
                              (List.filter
                                 (fun (d : Sell.download) ->
                                   List.exists (fun (e : W.edition) -> e.key = d.edition.key) eds)
                                 downloads)
                          in
                          List.iter add refused;
                          List.map (fun (p, b) -> ((if several then lang ^ "/" ^ p else p), b)) out)
                        groups
                  | _ -> []
                in
                finish { t with files; previews; guides; images; goods = Some goods; distribution })
      )

let memo = Lfm_deliver.Memo.create ()

let make ?par ?verify (i : input) =
  match verify with
  | Some _ -> make_fresh ?par ?verify i
  | None -> Lfm_deliver.Memo.find_or_make memo i (make_fresh ?par ?verify)

let product ?par ?(id = "spreadsheet") ctx =
  if not (Lfm_deliver.Context.exists ctx id) then None
  else
    let t = make ?par (Lfm_deliver.Context.input ctx id) in
    let stores = Lfm_deliver.Context.in_shops ctx id in
    (* The masters only the owner's Google account can make. *)
    let needed =
      match t.workbook with
      | Some w ->
          List.length w.editions * if List.mem_assoc Workbook.example w.datasets then 2 else 1
      | None -> 0
    in
    Some
      (Lfm_deliver.Product.v ctx ~id ~kind:Spreadsheet
         ~name:(if t.name = "" then "spreadsheet" else t.name)
         ~settings:t.settings ?goods:t.goods ~distribution:t.distribution ~previews:t.previews
         ~editions:(List.map (fun (f : file) -> (f.name, t.formulas)) t.files)
         ~owner:
           (if t.files <> [] && t.linked < needed then
              [
                Printf.sprintf
                  "the Google Sheets masters, %d of %d still to link (spreadsheet.sheets)"
                  (needed - t.linked) needed;
              ]
            else [])
         ?step:
           (if stores && t.files <> [] && t.listing = None then
              Some
                (Printf.sprintf "the files are built: write %s/%s for the shops, then compile"
                   folder Lfm_deliver.Shop_listing.file)
            else None)
         t.findings)

(* ── Tests ── *)

let%fixture in_tree f = Lfm_base.Fs.fixture_tree "testdata" f

let%fixture run ?verify ?(config = {|{"path": "s7m2x9q4w8e3r6t5y1u0", "sheets": {}}|})
    ?(edit = fun _ s -> s) ?(listings = []) ?(extra = []) set =
  in_tree @@ fun () ->
  Fs.with_temp_tree "spreadsheet" (fun root ->
      let dir = Filename.concat root folder in
      Fs.mkdir_p dir;
      List.iter
        (fun f ->
          match Fs.read (Filename.concat ("testdata/" ^ set) f) with
          | Some s -> Fs.write_atomic (Filename.concat dir f) (edit f s)
          | None -> ())
        ([ file; Plan.file ] @ listings);
      List.iter (fun (f, text) -> Fs.write_atomic (Filename.concat dir f) text) extra;
      let config = Result.to_option (Lfm_site.Config.parse ~file:"lfm.json" config) in
      make_fresh ?verify
        {
          (Lfm_deliver.Context.input (Lfm_deliver.Context.v root) "spreadsheet") with
          dir;
          config;
          config_file = "lfm.json";
          today = Option.get (Lfm_base.Day.parse "2025-12-09");
          seller = Some "Fox & Co";
        })

let%fixture quiet ~today:_ _ = []

(* The first occurrence only, as Go's tests edit their fixtures. *)
let%fixture replace_first s ~sub ~by =
  match Text.find s sub with
  | Some i ->
      String.sub s 0 i ^ by
      ^ String.sub s (i + String.length sub) (String.length s - i - String.length sub)
  | None -> s

let%fixture errors (t : t) =
  List.filter (fun (d : Diagnostic.t) -> d.severity = Severity.Error) t.findings

let%test
    "the budget checks, computes as expected, builds four files, and the native engines agree \
     [budget 1500ms: four workbooks written, recalculated and schema-validated]" =
  let t = run "budget" in
  errors t = []
  && t.buildable
  && List.map (fun (f : file) -> f.name) t.files
     = [
         "paycheck-monthly-budget-en.xlsx";
         "paycheck-monthly-budget-en-example.xlsx";
         "haushaltsbuch-de.xlsx";
         "haushaltsbuch-de-example.xlsx";
       ]
  && t.path = Some "s7m2x9q4w8e3r6t5y1u0"
  && t.goods <> None
  &&
  let ex = List.assoc W.example (List.assoc "en" t.fills) in
  List.for_all
    (fun (k, v) -> Fill.lookup ex k = Some (Value.Number v))
    [ ("income", 3200.); ("over", 2.); ("days", 12.) ]

let%test "a workbook names no AI and hedges nothing, at the JSON path of the text" =
  let check text =
    match W.read text with
    | Ok (w, json) -> meta ~file ~name:"" (Some json) w
    | Error _ -> failwith "the budget fixture reads"
  in
  let clean = Option.get (Fs.read ("testdata/budget/" ^ file)) in
  let leaky =
    replace_first clean ~sub:"3. Log: add every payment and income."
      ~by:"3. Log: this sheet was generated by ChatGPT; it is not financial advice."
  in
  check clean = []
  &&
  match check leaky with
  | [ d ] ->
      d.severity = Severity.Error
      && Rule_id.to_string d.rule = "deliver.meta"
      && Option.bind d.location (fun (l : Diagnostic.location) -> l.at) <> None
  | _ -> false

let%test "the same workbook writes the same bytes [budget 600ms: two builds]" =
  let a = run ~verify:quiet "budget" and b = run ~verify:quiet "budget" in
  List.map (fun (f : file) -> f.bytes) a.files = List.map (fun (f : file) -> f.bytes) b.files

let%test
    "every part re-reads as well-formed XML, and xmllint agrees when installed [budget 800ms: \
     xmllint processes]" =
  let t = run ~verify:quiet "budget" in
  let parts = List.concat_map (fun (f : file) -> f.written.parts) t.files in
  List.for_all
    (fun (n, b) -> (not (Filename.check_suffix n ".xml")) || Result.is_ok (Xml.read b))
    parts
  && (Sys.command "command -v xmllint >/dev/null 2>&1" <> 0
     || Lfm_testkit.with_temp_dir "xlsx-xmllint" (fun d ->
         let f = List.hd t.files in
         List.iteri
           (fun i (_, b) -> Fs.write_atomic (Filename.concat d (Printf.sprintf "p%02d.xml" i)) b)
           f.written.parts;
         Sys.command (Printf.sprintf "xmllint --noout %s/*.xml 2>/dev/null" (Filename.quote d)) = 0)
     )

let%test
    "a column too wide for Excel is a finding at its width, not a file left out [budget 200ms: a \
     workbook checked]" =
  let t =
    run ~verify:quiet
      ~edit:(fun f s ->
        if f = file then replace_first s ~sub:"\"widths\": [\n    2," ~by:"\"widths\": [\n    300,"
        else s)
      "budget"
  in
  (not t.buildable) && t.files = []
  && List.exists
       (fun (d : Diagnostic.t) ->
         Rule_id.to_string d.rule = "spreadsheet.workbook" && Text.contains d.message "Column A")
       t.findings

let%test "a formula the apps compute differently is reported [budget 200ms: a workbook checked]" =
  let t =
    run ~verify:quiet
      ~edit:(fun _ s -> replace_first s ~sub:{|"=SUM([data.n])"|} ~by:{|"=\"x\"&(1>0)"|})
      "torture"
  in
  List.exists
    (fun (d : Diagnostic.t) -> Text.contains d.message "joins TRUE or FALSE into text")
    t.findings

(* Excel answered a formula highlight whose expression was empty with "We found a problem with some
   content". *)
let%test
    "a formula highlight keeps its formula, relative to its range's first cell [budget 300ms: four \
     workbooks written]" =
  let t =
    run ~verify:quiet
      ~edit:(fun f s ->
        if f = file then replace_first s ~sub:{|"if": "<0",|} ~by:{|"if": "=[.spent]>[.budget]",|}
        else s)
      "budget"
  in
  t.files <> []
  && List.for_all
       (fun (f : file) ->
         let rules =
           List.concat_map
             (fun (n, b) ->
               if String.starts_with ~prefix:"xl/worksheets/" n then
                 match Xml.read b with
                 | Ok ws ->
                     List.concat_map
                       (fun cf ->
                         List.filter_map
                           (fun r ->
                             if Xml.attr r "type" = Some "expression" then
                               Option.map Xml.text (Xml.find r "formula")
                             else None)
                           (Xml.find_all cf "cfRule"))
                       (Xml.find_all ws "conditionalFormatting")
                 | Error _ -> [ "unreadable" ]
               else [])
             f.written.parts
         in
         rules = [ "D2>C2" ])
       t.files

let%test "the torture workbook calls every function but TODAY" =
  match Fs.read "testdata/torture/workbook.json" with
  | Some s ->
      let up = String.uppercase_ascii s in
      List.for_all (fun f -> f = Fn.TODAY || Text.contains up (Fn.name f ^ "(")) Fn.all
  | None -> false

(* Go's torture workbook holds =IF("","y","n"), which Excel answers #VALUE! (Go said "n"); it stays
   as Go wrote it, so the file is written here past that finding, and Formualizer must agree with
   every cell, the errors included. *)
let%test
    "every function's edge cases: Formualizer computes the torture workbook as lfm does [budget \
     600ms: a recalculation]" =
  match Option.map W.read (Fs.read "testdata/torture/workbook.json") with
  | Some (Ok (w, _)) ->
      let ed, problems = Layout.make ~now:46314 w (List.hd w.editions) in
      let f, found = Fill.fill ed w W.empty in
      let written = Xlsx.write ~created:"2026-10-19T00:00:00Z" (Xlsx.palette "") f in
      problems = [] && found = []
      && Package.check written.parts = []
      && Verify.second_opinion ~today:ed.today
           [ { Verify.name = "torture.xlsx"; bytes = Xlsx.zip written; written } ]
         = []
  | _ -> false

(* The written parts of the budget, pinned by size and digest: a change to the writer shows here as
   the parts it changed. LFM_UPDATE_GOLDEN=1 rewrites the manifest; review its diff. *)
let%test
    "the budget's written parts match their golden manifest [budget 300ms: four workbooks written \
     and zipped, the start guides printed]" =
  let t = run ~verify:quiet "budget" in
  let manifest =
    String.concat ""
      (List.concat_map
         (fun (f : file) ->
           List.map
             (fun (n, b) ->
               Printf.sprintf "%s/%s %d %s\n" f.name n (String.length b)
                 (String.sub (Digest.to_hex (Digest.string b)) 0 16))
             f.written.parts)
         t.files)
  in
  let golden = "testdata/golden/spreadsheet-budget.txt" in
  if Sys.getenv_opt "LFM_UPDATE_GOLDEN" = Some "1" then (
    let root = Option.value (Sys.getenv_opt "DUNE_SOURCEROOT") ~default:"../../../.." in
    Fs.write_atomic (Filename.concat root ("lib/spreadsheet/" ^ golden)) manifest;
    true)
  else Fs.read golden = Some manifest

(* The Codex trial (2026-12-13) sold an English and a German edition in shops: lfm built one
   package with one listing and English images, so the agent wrote listing-de.md and a script for
   a German package at its own price. *)
let%test
    "one shop package per edition language: its own listing, price, facts and images [budget \
     3000ms: two languages' images painted, four workbooks written]" =
  let shops = {|{"sell": "shops", "sheets": {}}|} in
  let t = run ~verify:quiet ~config:shops ~listings:[ "listing.md"; "listing.de.md" ] "budget" in
  let get p = Option.value (List.assoc_opt p t.distribution) ~default:"" in
  let has p sub = Text.contains (get p) sub in
  let images lang = Option.value (List.assoc_opt lang t.images) ~default:[] in
  let fallback = run ~verify:quiet ~config:shops ~listings:[ "listing.md" ] "budget" in

  let warned =
    List.exists
      (fun (d : Diagnostic.t) ->
        Rule_id.to_string d.rule = "deliver.listing"
        && Text.contains d.message "there is no listing.de.md")
      fallback.findings
  in
  errors t = []
  && List.for_all
       (fun p -> List.mem_assoc p t.distribution)
       [
         "en/paycheck-monthly-budget-en.xlsx";
         "en/paycheck-monthly-budget-en-start.pdf";
         "en/images/01-dashboard.jpg";
         "en/stores/etsy.md";
         "de/haushaltsbuch-de-example.xlsx";
         "de/images/01-uebersicht.jpg";
         "de/stores/gumroad.md";
         "de/README.md";
       ]
  && (not
        (List.exists
           (fun (p, _) -> Text.contains p "haushaltsbuch-de")
           (List.filter (fun (p, _) -> String.starts_with ~prefix:"en/" p) t.distribution)))
  (* Named in the edition's own language, never the English slug. *)
  && (not
        (List.exists
           (fun (p, _) -> String.starts_with ~prefix:"de/" p && Text.contains p "paycheck")
           t.distribution))
  && has "de/stores/gumroad.md" "`haushaltsbuch-de.xlsx`"
  && has "de/stores/etsy.md" "`haushaltsbuch-de-start.pdf`"
  && has "de/stores/etsy.md" "12.00 EUR"
  && has "de/stores/etsy.md" "Haushaltsbuch"
  && has "en/stores/etsy.md" "12.00 USD"
  && has "de/README.md" "6 Blätter"
  && has "de/README.md" "Ausgaben: DE (EUR)"
  && (not (has "de/README.md" "EN (USD)"))
  && images "en" <> []
  && images "de" <> []
  && List.map (fun (i : Pictures.image) -> i.jpeg) (images "en")
     <> List.map (fun (i : Pictures.image) -> i.jpeg) (images "de")
  && (not
        (List.exists
           (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "deliver.listing")
           t.findings))
  && warned
  && Text.contains
       (Option.value (List.assoc_opt "de/stores/etsy.md" fallback.distribution) ~default:"")
       "Paycheck Budget"

let%test
    "a listing in a language no edition is in is a finding [budget 1500ms: a workbook built, its \
     images painted]" =
  let t =
    run ~verify:quiet
      ~extra:[ ("listing.fr.md", "# Listing: X\n") ]
      ~config:{|{"sell": "shops", "sheets": {}}|} ~listings:[ "listing.md" ] "budget"
  in
  List.exists
    (fun (d : Diagnostic.t) ->
      Rule_id.to_string d.rule = "deliver.listing"
      && Text.contains d.message "listing.fr.md lists in fr")
    t.findings

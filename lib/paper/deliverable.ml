open Lfm_base
module R = Paper_rules
module C = Lfm_site.Config
module P = Lfm_lang.Markdown.Paper
module T = Lfm_office.Theme
module B = Lfm_native.Bib

type input = {
  dir : string;
  config : C.t option;
  config_file : string;
  offers : string list;
  taken : string -> bool;
  lang : string;
  seller : string option;
}

type t = {
  name : string;
  plan : Plan.t option;
  buildable : bool;
  pages : int;
  pdf_name : string;
  pdf : string option;
  web : string option;
  previews : (string * string) list;
  path : string option;
  output : (string * string) list;
  findings : Diagnostic.t list;
}

let folder = "deliverables/paper"
let file = "paper.md"
let bib_file = "references.bib"
let styles = [ "apa"; "ieee"; "vancouver"; "chicago"; "nature" ]
let slug title = Lfm_base.Slug.make ~max:60 ~fallback:"paper" title

(* The formulas of a paper, each once, in order: (display, tex) with the first line it is on. *)
let formulas (paper : P.t) =
  let seen = Hashtbl.create 32 and out = ref [] in
  let add key line =
    if not (Hashtbl.mem seen key) then (
      Hashtbl.replace seen key ();
      out := (key, line) :: !out)
  in
  P.walk
    (fun (b : P.block) ->
      match b.kind with Equation { tex; _ } -> add (true, tex) b.line | _ -> ())
    paper.blocks;
  P.iter_inlines
    (function P.Math { tex; display; line } -> add (display, tex) line | _ -> ())
    paper.blocks;
  List.rev !out

let data_url ext bytes =
  let mime =
    match String.lowercase_ascii ext with
    | "png" -> "image/png"
    | "jpg" | "jpeg" -> "image/jpeg"
    | "svg" -> "image/svg+xml"
    | _ -> "application/octet-stream"
  in
  "data:" ^ mime ^ ";base64," ^ Base64.encode bytes

let make_fresh ?(par = Lfm_par.sequential) (i : input) =
  let findings = ref [] in
  let add d = findings := d :: !findings in
  let get k = Option.bind i.config (fun c -> C.get c [ k ]) in
  let str k = match get k with Some { value = String s; _ } -> Some s | _ -> None in
  let at_key k =
    match (get k, i.config) with
    | Some v, _ -> C.location v.origin
    | None, Some c -> C.location c.origin
    | None, None -> Diagnostic.file ~line:1 i.config_file
  in
  let config_error k message fix = add (Rule.report R.config ~at:(at_key k) message ~fix) in
  let lang = match str "language" with Some l when l <> "" -> l | _ -> i.lang in
  (* ── lfm.json ── *)
  let path =
    match i.config with
    | None ->
        add
          (Rule.report R.config
             ~at:(Diagnostic.file ~line:1 i.config_file)
             "deliverables/paper exists, but lfm.json has no deliverables.paper."
             ~fix:
               (Printf.sprintf
                  {|Add "deliverables": {"paper": {"path": "%s"}} to lfm.json; lfm config deliverables.paper describes every key.|}
                  (Lfm_deliver.Path.fresh ())));
        None
    | Some _ -> (
        (match str "sell" with
        | Some s when s <> "page" ->
            config_error "sell"
              (Printf.sprintf "deliverables.paper.sell %s: a paper sells on its page."
                 (Text.quote s))
              "Set sell to \"page\", or leave it out."
        | _ -> ());
        let bad message =
          config_error "path" message
            (Printf.sprintf
               "Set deliverables.paper.path to \"%s\", and point the checkout's success URL at it. \
                Anyone who knows the path can download the paper."
               (Lfm_deliver.Path.fresh ()));
          None
        in
        match str "path" with
        | None -> bad "The paper sells on its page but deliverables.paper has no path."
        | Some p when not (Lfm_deliver.Path.valid p) ->
            bad
              (Printf.sprintf
                 "deliverables.paper.path %s is not an unguessable folder name of at least %d \
                  lowercase letters, digits or single hyphens."
                 (Text.quote p) Lfm_deliver.Path.min_length)
        | Some p when i.taken p ->
            bad
              (Printf.sprintf "deliverables.paper.path %s is already a page or folder of the site."
                 (Text.quote p))
        | Some p -> Some p)
  in
  (match str "offer" with
  | Some o when not (List.mem o i.offers) ->
      config_error "offer"
        (Printf.sprintf "deliverables.paper.offer %s names no offer in offers." (Text.quote o))
        "Use the key of the offer that sells the paper."
  | _ -> ());
  let style =
    match str "style" with
    | None -> B.Apa
    | Some s -> (
        match B.style_of_string s with
        | Some st -> st
        | None ->
            config_error "style"
              (Printf.sprintf "deliverables.paper.style %s is no citation style lfm has."
                 (Text.quote s))
              ("Use " ^ Text.list_and styles ^ ": the style of the venue the paper follows.");
            B.Apa)
  in
  let paper_size =
    let default () =
      match Lfm_office.Paper.defaults lang with
      | k :: _ -> Option.value ~default:Lfm_office.Paper.a4 (Lfm_office.Paper.find k)
      | [] -> Lfm_office.Paper.a4
    in
    match str "paper" with
    | None -> default ()
    | Some k -> (
        match Lfm_office.Paper.find k with
        | Some p -> p
        | None ->
            config_error "paper"
              (Printf.sprintf "deliverables.paper.paper %s is no paper lfm prints on."
                 (Text.quote k))
              "Use a4 or letter, or leave it out for the language's own.";
            default ())
  in
  let columns =
    match get "columns" with
    | None -> 1
    | Some { value = Int (1 | 2) as v; _ } -> ( match v with Int n -> n | _ -> 1)
    | Some _ ->
        config_error "columns" "deliverables.paper.columns is neither 1 nor 2."
          "Use 1 for a preprint's single column, 2 for a conference's two.";
        1
  in
  let review = match get "review" with Some { value = Bool b; _ } -> b | _ -> false in
  let none =
    {
      name = "";
      plan = None;
      buildable = false;
      pages = 0;
      pdf_name = "";
      pdf = None;
      web = None;
      previews = [];
      path;
      output = [];
      findings = [];
    }
  in
  let finish t = { t with findings = List.rev !findings } in
  (* ── concept.md ── *)
  let concept_file = Filename.concat i.dir Plan.file in
  let plan =
    Option.map
      (fun text ->
        let p, problems = Plan.read text in
        List.iter (fun (line, m, fix) -> add (Rule.at R.concept concept_file ~line m ~fix)) problems;
        p)
      (Fs.read concept_file)
  in
  let paper_file = Filename.concat i.dir file in
  match (plan, Fs.read paper_file) with
  | None, _ ->
      add
        (Rule.at R.source concept_file "deliverables/paper has no concept.md."
           ~fix:
             "Write the concept first: thesis, kind, outline, evidence and look, as the lfm-paper \
              skill shows.");
      finish none
  | Some plan, None ->
      add
        (Rule.at R.source paper_file "deliverables/paper has no paper.md."
           ~fix:"Write the paper in paper.md: front matter, then the sections the concept outlines.");
      finish { none with plan = Some plan }
  | Some plan, Some source -> (
      let theme = T.resolve plan.look in
      List.iter
        (fun m -> add (Rule.at R.concept concept_file ~line:plan.look_line m ~fix:T.design_hint))
        (T.color_problems theme);
      (* ── fonts ── *)
      let rules = { Lfm_office.Fonts.fonts = R.fonts; faces = R.faces } in
      let fonts, font_findings = Lfm_office.Fonts.load ~rules ~dir:i.dir ~shown:i.dir in
      List.iter add font_findings;
      List.iter add
        (Lfm_office.Fonts.want fonts ~rules ~shown:i.dir ~concept:concept_file ~line:plan.look_line
           ~theme);
      let text_face = if theme.text = "" then None else Lfm_office.Fonts.regular fonts theme.text in
      let heading_face =
        if theme.heading = "" || theme.heading = theme.text then None
        else Lfm_office.Fonts.regular fonts theme.heading
      in
      (* ── paper.md ── *)
      let source_errors = ref false in
      let src line m fix =
        source_errors := true;
        add (Rule.at R.source paper_file ~line m ~fix)
      in
      let paper = P.read ~lang source in
      List.iter (fun (p : Lfm_lang.Markdown.problem) -> src p.line p.message p.hint) paper.problems;
      let front, front_problems = Front.read paper in
      List.iter (fun (line, m, fix) -> src line m fix) front_problems;
      (* An organisation is the author only as the publisher the owner named. *)
      let seller = Option.map String.trim i.seller |> Option.value ~default:"" in
      List.iter
        (fun (a : Front.author) ->
          if a.organization && a.name <> seller then
            if seller = "" then
              src a.line
                (Printf.sprintf
                   "Author %s is an organisation, but lfm.json names no seller, the only \
                    organisation a paper may name as its author."
                   (Text.quote a.name))
                "Ask the owner who the authors are and who publishes the paper; set \"seller\": \
                 {\"name\": \"…\"} in lfm.json to the publisher's name and write that name here, \
                 or name the authors as persons."
            else
              src a.line
                (Printf.sprintf "Author %s is an organisation, but lfm.json's seller.name is %s."
                   (Text.quote a.name) (Text.quote seller))
                (Printf.sprintf
                   "Name the organisation as lfm.json does, %s, or name the authors the owner gave \
                    as persons."
                   (Text.quote seller)))
        front.authors;
      let summary = plan.kind = Some Plan.Whitepaper in
      let numbers = Numbering.make ~summary paper in
      (match numbers.abstract_section with
      | Some line when front.abstract <> "" ->
          src line
            (if summary then
               "The executive summary is written twice: as abstract: in the front matter and as \
                this leading section."
             else
               "The abstract is written twice: as abstract: in the front matter and as this \
                leading section.")
            "Keep one: the front matter's abstract: or the leading section, which lfm sets in the \
             title block and leaves out of the body."
      | _ -> ());
      (* ── references ── *)
      let bib_path = Filename.concat i.dir bib_file in
      let bib_text = Fs.read bib_path in
      let entries, bib_problems = Refs.parse (Option.value ~default:"" bib_text) in
      List.iter
        (fun (p : Refs.problem) ->
          add (Rule.at R.references bib_path ~line:p.line p.message ~fix:p.hint))
        bib_problems;
      let lock_path = Filename.concat i.dir Lock.file in
      let lock =
        match Fs.read lock_path with
        | None -> []
        | Some text -> (
            match Lock.parse text with
            | Ok l -> l
            | Error e ->
                add
                  (Rule.at R.references lock_path
                     (lock_path ^ " cannot be read: " ^ e ^ ".")
                     ~fix:
                       "Restore it from version control, or fetch every record again with lfm \
                        paper cite; never edit it by hand.");
                [])
      in
      List.iter
        (fun (f : Refs.finding) ->
          add (Rule.at R.references f.file ~line:f.line f.message ~fix:f.fix))
        (Refs.check ~paper ~paper_file ~bib:entries ~bib_file:bib_path ~lock);
      let library =
        match bib_text with
        | None -> None
        | Some text -> (
            match B.read ~file:bib_path B.Bibtex text with
            | Ok l -> Some l
            | Error e ->
                add
                  (Rule.report Base_rules.internal
                     ("lfm could not read references.bib: " ^ e)
                     ~fix:"Report this to lfm with the file that caused it.");
                None)
      in
      let cited = Numbering.cite ~style ~language:lang library paper in
      Option.iter
        (fun e ->
          add
            (Rule.report Base_rules.internal
               ("lfm could not format the references: " ^ e)
               ~fix:"Report this to lfm with references.bib."))
        cited.error;
      (* ── layout ── *)
      let layout = Html.layout theme ~text:text_face ~paper:paper_size ~columns in
      if layout.measure > 80. || layout.measure < 40. then
        add
          (Rule.at R.layout concept_file ~line:plan.look_line
             (Printf.sprintf "A column's line holds about %.0f characters; prose reads at 45 to 75."
                layout.measure)
             ~fix:
               "Pick a text family of ordinary width, or set columns to 2 in lfm.json for a wide \
                face.");
      (* ── charts: their specs, data files and design ── *)
      let charts = Hashtbl.create 8 in
      P.walk
        (fun (b : P.block) ->
          match b.kind with
          | Chart { spec; spec_line; _ } -> (
              let parsed, problems = Chart.parse spec in
              List.iter
                (fun (p : Chart.problem) ->
                  add
                    (Rule.at R.figures paper_file
                       ~line:(spec_line + p.line - 1)
                       p.message ~fix:p.fix))
                problems;
              match parsed with
              | None -> ()
              | Some s -> (
                  let data_path = Filename.concat i.dir s.data in
                  match Fs.read data_path with
                  | None ->
                      add
                        (Rule.at R.figures paper_file
                           ~line:
                             (spec_line
                             + Option.value ~default:1 (List.assoc_opt "data" s.lines)
                             - 1)
                           (Printf.sprintf "The chart's data file %s is missing."
                              (Text.quote s.data))
                           ~fix:"Put the CSV in data/ and name it as data: data/<file>.csv.")
                  | Some text ->
                      let csv, csv_problems = Csv.parse text in
                      List.iter
                        (fun (p : Csv.problem) ->
                          add
                            (Rule.at R.figures data_path ~line:p.line ~column:p.column p.message
                               ~fix:
                                 "Fix the row: one header line, a value per column, numbers with a \
                                  point."))
                        csv_problems;
                      List.iter
                        (fun (f : Chart.finding) ->
                          let rule =
                            match f.rule with `Figures -> R.figures | `Design -> R.design
                          in
                          match f.where with
                          | Chart.Spec l ->
                              add
                                (Rule.at rule paper_file
                                   ~line:(spec_line + l - 1)
                                   f.message ~fix:f.fix)
                          | Chart.Data (l, c) ->
                              add (Rule.at rule data_path ~line:l ~column:c f.message ~fix:f.fix))
                        (Chart.check s csv);
                      (* Error bars a reader cannot read without their definition. *)
                      let caption =
                        match b.kind with Chart { caption; _ } -> P.plain caption | _ -> ""
                      in
                      let defines =
                        List.exists
                          (Text.contains (Utf8.lowercase caption))
                          [
                            "sd";
                            "s.d.";
                            "standard deviation";
                            "se";
                            "standard error";
                            "ci";
                            "confidence interval";
                            "interval";
                            "standardabweichung";
                            "standardfehler";
                            "konfidenzintervall";
                            "écart-type";
                            "intervalle";
                            "desviación";
                            "intervalo";
                          ]
                      in
                      if (s.error <> None || s.lower <> None || s.error_kind <> None) && not defines
                      then
                        add
                          (Rule.at R.design paper_file ~line:b.line
                             "The chart's error bars are not defined in its caption."
                             ~fix:
                               "Say in the caption what the bars show (standard deviation, \
                                standard error or 95% confidence interval) and the n behind them.");
                      Hashtbl.replace charts b.line (s, csv)))
          | _ -> ())
        paper.blocks;
      (* ── figures: their image files, sharp enough at the width they print ── *)
      let raster = ref [] and svgs = Hashtbl.create 4 in
      P.walk
        (fun (b : P.block) ->
          match b.kind with
          | Figure { src; _ } when Filename.check_suffix (String.lowercase_ascii src) ".svg" -> (
              match Fs.read (Filename.concat i.dir src) with
              | Some bytes -> Hashtbl.replace svgs src bytes
              | None ->
                  add
                    (Rule.at R.figures paper_file ~line:b.line
                       (Printf.sprintf "The figure %s is missing." (Text.quote src))
                       ~fix:"Put the file in images/ and name it as images/<file>."))
          | Figure { src; _ } -> raster := ((), b.line, src) :: !raster
          | _ -> ())
        paper.blocks;
      let pictures, picture_problems =
        Lfm_office.Images.load ~dir:i.dir ~shown:folder (List.rev !raster)
      in
      List.iter
        (fun ((), line, m, fix) -> add (Rule.at R.figures paper_file ~line m ~fix))
        picture_problems;
      P.walk
        (fun (b : P.block) ->
          match b.kind with
          | Figure { src; pairs; _ } -> (
              match Hashtbl.find_opt pictures src with
              | Some (p : Lfm_office.Images.picture) ->
                  let share = Option.value ~default:1. (Html.width_share pairs) in
                  let inches = layout.column *. share /. 72. in
                  let dpi = float_of_int p.px /. inches in
                  if dpi < 300. then
                    add
                      (Rule.at R.figures ~severity:Severity.Warning paper_file ~line:b.line
                         (Printf.sprintf
                            "%s prints at %.0f dpi: %d pixels across %.1f cm of the column."
                            (Text.quote src) dpi p.px (inches *. 2.54))
                         ~fix:
                           (Printf.sprintf
                              "Export it at least %d pixels wide, or as SVG; print needs 300 dpi."
                              (int_of_float (Float.ceil (inches *. 300.)))))
              | None -> ())
          | _ -> ())
        paper.blocks;
      (* ── math ── *)
      let math = Hashtbl.create 32 in
      let fs = formulas paper in
      (match Lfm_native.Math.layout_all ~size:(Html.math_size layout) (List.map fst fs) with
      | Ok results ->
          List.iter2
            (fun ((key, line) : (bool * string) * int) r ->
              match r with
              | Ok m -> Hashtbl.replace math key m
              | Error e ->
                  src line
                    (Printf.sprintf "The formula %s cannot be set: %s." (Text.quote (snd key)) e)
                    "Write it as KaTeX reads LaTeX: amsmath environments, \\frac, \\sum, \\tag; no \
                     packages or macros of your own.")
            fs results
      | Error e ->
          add
            (Rule.report Base_rules.internal
               ("lfm could not lay the formulas out: " ^ e)
               ~fix:"Report this to lfm with the paper that caused it."));
      (* ── the text ── *)
      List.iter add (Checks.structure ~kind:plan.kind ~file:paper_file paper front numbers);
      List.iter add (Checks.length ~plan ~file:paper_file ~concept:concept_file paper numbers);
      List.iter add (Checks.figures ~file:paper_file paper numbers);
      List.iter add (Checks.writing ~lang ~style ~file:paper_file paper);
      List.iter add (Checks.meta ~lang ~file:paper_file paper front);
      List.iter add
        (Checks.coverage ~file:paper_file ~text:text_face ~heading:heading_face paper front);
      List.iter add (Checks.machine ~lang ~file:paper_file paper);
      let t0 = { none with name = front.title; plan = Some plan } in
      let buildable =
        (not !source_errors) && text_face <> None
        && not
             (List.exists
                (fun (d : Diagnostic.t) ->
                  d.severity = Severity.Error
                  && (d.rule = Rule.id R.fonts || d.rule = Rule.id R.config))
                !findings)
      in
      if not buildable then finish t0
      else
        let chart_html line width =
          Option.map
            (fun (s, csv) -> Chart.render ~theme ~lang ~width s csv)
            (Hashtbl.find_opt charts line)
        in
        let image src =
          match Hashtbl.find_opt pictures src with
          | Some (p : Lfm_office.Images.picture) -> Some (data_url p.ext p.bytes)
          | None -> Option.map (data_url "svg") (Hashtbl.find_opt svgs src)
        in
        let input =
          {
            Html.lang;
            style;
            theme;
            fonts;
            front;
            paper;
            summary;
            numbers;
            cited;
            math;
            chart = chart_html;
            image;
          }
        in
        let web = Html.web input in
        let print_html = Html.print input layout in
        let pdf_name = slug front.title ^ ".pdf" in
        let web_name = slug front.title ^ ".html" in
        let printed =
          match
            Lfm_par.map ~heavy:true par (fun () -> Html.pdf input layout ~review ~dir:i.dir) [ () ]
          with
          | [ r ] -> r
          | _ -> Error "no print"
        in
        match printed with
        | Error why ->
            add
              (Rule.at R.layout paper_file
                 ("lfm could not print the paper: " ^ why ^ ".")
                 ~fix:"Report it to lfm with the paper: this is lfm's fault.");
            finish { t0 with buildable = true; web = Some web }
        | Ok (b : Lfm_native.Print.book) ->
            List.iter
              (fun id ->
                add
                  (Rule.at R.layout paper_file
                     (Printf.sprintf "The link to #%s finds no place in the PDF." id)
                     ~fix:"Report it to lfm with the paper: every label it numbers has a place."))
              b.unlinked;
            let w = Numbering.words lang in
            let version =
              if front.version <> "" then front.version
              else Option.value ~default:"" (str "version")
            in
            let about =
              List.filter (( <> ) "")
                [
                  String.concat ", " (List.map (fun (a : Front.author) -> a.name) front.authors);
                  String.concat " \u{00B7} "
                    (List.filter (( <> ) "")
                       [ front.date; (if version = "" then "" else w.version ^ " " ^ version) ]);
                  (match Front.abstract ~kind:plan.kind paper front with
                  | Some (text, _) -> String.concat " " (String.split_on_char '\n' text)
                  | None -> "");
                ]
            in
            let files =
              [
                {
                  Lfm_deliver.Download.name = pdf_name;
                  label = "PDF";
                  note = w.download_pdf;
                  size = String.length b.pdf;
                };
              ]
              @
              match bib_text with
              | Some text ->
                  [
                    {
                      Lfm_deliver.Download.name = bib_file;
                      label = "BibTeX";
                      note = w.download_bib;
                      size = String.length text;
                    };
                  ]
              | None -> []
            in
            let page =
              Lfm_deliver.Download.html
                {
                  lang;
                  heading = front.title;
                  title = front.title;
                  subtitle = front.subtitle;
                  about;
                  thanks = "";
                  links = [ { label = "HTML"; url = web_name; note = w.download_html } ];
                  files;
                  keep = "";
                }
            in
            let output =
              match path with
              | Some p -> (
                  [
                    (p ^ "/index.html", page); (p ^ "/" ^ pdf_name, b.pdf); (p ^ "/" ^ web_name, web);
                  ]
                  @ match bib_text with Some text -> [ (p ^ "/" ^ bib_file, text) ] | None -> [])
              | None -> []
            in
            finish
              {
                t0 with
                buildable = true;
                pages = b.pages;
                pdf_name;
                pdf = Some b.pdf;
                web = Some web;
                previews = [ ("paper.html", web); ("print.html", print_html) ];
                output;
              })

(* What a paper is made from, as one digest: its folder's files and its config. *)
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
         i.lang,
         files )
       [])

(* Each paper's last result in this process, by folder: an unchanged paper answers at once in lfm
   dev and the agent's hook. The path check depends on the site, so it runs again. *)
let memo : (string, Digest.t * t) Hashtbl.t = Hashtbl.create 4
let memo_lock = Mutex.create ()

let make ?par (i : input) =
  let k = key i in
  match Mutex.protect memo_lock (fun () -> Hashtbl.find_opt memo i.dir) with
  | Some (k', t) when k' = k && match t.path with Some p -> not (i.taken p) | None -> true -> t
  | _ ->
      let t = make_fresh ?par i in
      Mutex.protect memo_lock (fun () -> Hashtbl.replace memo i.dir (k, t));
      t

(* ── Tests ── *)

let%fixture run ?(config = {|{"path": "p4k8qz2vbx7kw9rn3hcd", "version": "1.0"}|})
    ?(seller = Some "Riverside Systems Lab") ?(edit = fun _ s -> s) () =
  Lfm_testkit.with_temp_dir "paper" (fun root ->
      let dir = Filename.concat root folder in
      let src = "testdata/example" in
      List.iter
        (fun rel ->
          match Fs.read (Filename.concat src rel) with
          | Some s ->
              let p = Filename.concat dir rel in
              Fs.mkdir_p (Filename.dirname p);
              Fs.write_atomic p (edit rel s)
          | None -> ())
        (Fs.files_under src);
      let config = Result.to_option (C.parse ~file:"lfm.json" config) in
      make_fresh
        {
          dir;
          config;
          config_file = "lfm.json";
          offers = [];
          taken = (fun _ -> false);
          lang = "en";
          seller;
        })

let%fixture show (t : t) =
  List.map
    (fun (d : Diagnostic.t) ->
      Rule_id.to_string d.rule ^ ": "
      ^ (match d.location with
        | Some { at = Some p; file } -> Filename.basename file ^ ":" ^ string_of_int p.line ^ ": "
        | _ -> "")
      ^ d.message)
    t.findings

let%test
    "the example paper checks clean, prints its pages and ships its download page [budget 1500ms: \
     a paper with two charts, a table and three equations laid out and printed]" =
  let t = run () in
  if show t <> [] then List.iter prerr_endline (show t);
  show t = []
  && t.buildable && t.pages = 10
  && t.pdf_name = "how-much-do-the-higher-deflate-levels-buy.pdf"
  && List.map fst t.output
     = [
         "p4k8qz2vbx7kw9rn3hcd/index.html";
         "p4k8qz2vbx7kw9rn3hcd/how-much-do-the-higher-deflate-levels-buy.pdf";
         "p4k8qz2vbx7kw9rn3hcd/how-much-do-the-higher-deflate-levels-buy.html";
         "p4k8qz2vbx7kw9rn3hcd/references.bib";
       ]

let%test
    "an organisation author is the seller lfm.json names; without a seller the error says to ask \
     the owner [budget 1500ms: two papers checked and printed]" =
  let source t =
    List.filter_map
      (fun (d : Diagnostic.t) ->
        if Rule_id.to_string d.rule = "paper.source" then Some d.message else None)
      t.findings
  in
  source (run ~seller:(Some "Paper2") ())
  = [
      "Author \"Riverside Systems Lab\" is an organisation, but lfm.json's seller.name is \
       \"Paper2\".";
    ]
  &&
  match source (run ~seller:None ()) with
  | [ m ] -> Text.contains m "names no seller"
  | _ -> false

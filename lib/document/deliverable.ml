open Lfm_base
module R = Document_rules
module M = Lfm_lang.Markdown
module SL = Lfm_deliver.Shop_listing
module T = Lfm_office.Theme

type input = Lfm_deliver.Context.input

type file = {
  name : string;
  edition : Edition.t;
  doc : Source.t;
  docx : string;
  pdf : string;
  pages : int;
}

type t = {
  name : string;
  plan : Plan.t option;
  buildable : bool;
  editions : Edition.t list;
  documents : int;
  fields : int;
  linked : int;
  files : file list;
  listing : SL.t option;
  previews : (string * string) list;
  zips : Sell.download list;
  path : string option;
  settings : Lfm_deliver.Settings.t;
  goods : Lfm_deliver.Goods.t option;
  distribution : (string * string) list;
  findings : Diagnostic.t list;
}

let folder = "deliverables/document"

let make_fresh ?(par = Lfm_par.sequential) (i : input) =
  (* Every file written is validated against the docx schemas: their compile runs beside
     the work until then. *)
  Lfm_native.Xsd.prepare Docx;
  let findings = ref [] in
  let add d = findings := d :: !findings in
  let str = Lfm_deliver.Settings.string i in
  let at_key = Lfm_deliver.Settings.at i in
  (* ── lfm.json ── *)
  let settings, problems = Lfm_deliver.Settings.read ~kind:"document" ~config:R.config i in
  List.iter add problems;
  let i = { i with lang = settings.lang } in
  let sell = settings.sell and path = settings.path in
  let papers, problems = Lfm_deliver.Settings.papers ~config:R.config i in
  List.iter add problems;
  let docs_cfg, problems = Lfm_deliver.Settings.masters ~key:"docs" ~app:Docs ~rule:R.docs i in
  List.iter add problems;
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
  let none =
    {
      name = "";
      plan;
      buildable = false;
      editions = [];
      documents = 0;
      fields = 0;
      linked = 0;
      files = [];
      listing = None;
      previews = [];
      zips = [];
      path;
      settings;
      goods = None;
      distribution = [];
      findings = [];
    }
  in
  let finish t = { t with findings = List.rev !findings } in
  match plan with
  | None ->
      add
        (Rule.at R.source concept_file "deliverables/document has no concept.md."
           ~fix:
             "Write the concept first: buyer, promise, documents and look, as the lfm-document \
              skill shows.");
      finish none
  | Some plan ->
      let name = plan.name in
      let theme = T.resolve plan.look in
      (* ── fonts ── *)
      let rules = { Lfm_office.Fonts.fonts = R.fonts; faces = R.faces } in
      let fonts, font_findings = Lfm_office.Fonts.load ~rules ~dir:i.dir ~shown:i.dir in
      List.iter add font_findings;
      List.iter add
        (Lfm_office.Fonts.want fonts ~rules ~shown:i.dir ~concept:concept_file ~line:plan.look_line
           ~theme);
      let text_face, heading_face = Lfm_office.Fonts.set_in fonts theme in
      let langs, docs, parse_errors =
        Lfm_office.Sources.load ~par ~kind:Plan.kind ~dir:i.dir ~source:R.source ~concept:R.concept
          ~read:Source.read ~add
          ~output:(fun (d : Source.t) ->
            if d.title = "" then None else Some (Start.file_name d.title "docx"))
          plan.planned
      in
      let source_errors = ref parse_errors in
      (* ── pictures ── *)
      let pictures, picture_problems =
        Lfm_office.Images.load ~dir:i.dir ~shown:folder
          (List.concat_map
             (fun (d : Source.t) ->
               let out = ref [] in
               Source.walk
                 (fun b ->
                   match b.kind with
                   | M.Image { src; _ } -> out := (d, b.line, src) :: !out
                   | _ -> ())
                 d.blocks;
               List.rev !out)
             docs)
      in
      List.iter
        (fun ((d : Source.t), line, m, fix) ->
          source_errors := true;
          add (Rule.at R.source d.file ~line m ~fix))
        picture_problems;
      (* ── editions and the theme on their papers ── *)
      let editions = Edition.all ~langs ~papers in
      let metrics =
        List.map
          (fun (p : Lfm_office.Paper.t) ->
            (p.key, T.layout theme p ~text:text_face ~heading:heading_face))
          (List.sort_uniq compare (List.map (fun (e : Edition.t) -> e.paper) editions))
      in
      List.iter add
        (Checks.theme ~metrics:(List.map snd metrics) ~concept:concept_file ~line:plan.look_line);
      let narrowest =
        List.fold_left (fun w (_, (m : T.metrics)) -> Float.min w m.text_width) infinity metrics
      in
      (* ── content ── *)
      List.iter
        (fun (d : Source.t) ->
          List.iter add (Checks.content d);
          if narrowest < infinity then
            List.iter add (Checks.design d ~pictures ~text_width:narrowest);
          List.iter add (Checks.coverage d ~text:text_face ~heading:heading_face);
          List.iter add
            (Lfm_deliver.Meta.findings ~lang:d.lang
               ~about_ai:(Lfm_lang.Leak.names_ai ~lang:d.lang name)
               ~what:"The document"
               (List.map (fun (line, t) -> (Diagnostic.file ~line d.file, t)) (Source.texts d))))
        docs;
      let fields = List.fold_left (fun n d -> n + Source.fields d) 0 docs in
      let linked = List.length docs_cfg in
      List.iter
        (fun (k, _) ->
          if not (List.exists (fun (d : Source.t) -> d.lang ^ "/" ^ d.key = k) docs) then
            add
              (Rule.report R.docs ~at:(at_key "docs")
                 (Printf.sprintf "deliverables.document.docs %s names no document of the set."
                    (Text.quote k))
                 ~fix:
                   "Key each master by its language folder and file name, such as \"en/invoice\"."))
        docs_cfg;
      (* ── listings, one per language ── *)
      let listing, listings, problems =
        SL.read_all ?copy:i.copy ~dir:i.dir ~kind:"document" ~lang:i.lang ~langs
          ~shops:(sell = Shops) ~offer:i.offer ()
      in
      List.iter add problems;
      let listing = Option.map (fun l -> (Filename.concat i.dir SL.file, l)) listing in
      let t0 =
        {
          none with
          name;
          editions;
          documents = List.length plan.planned;
          fields;
          linked;
          listing = Option.map snd listing;
        }
      in
      let buildable =
        (not !source_errors) && text_face <> None && editions <> [] && docs <> []
        && not
             (List.exists
                (fun (d : Diagnostic.t) ->
                  d.severity = Severity.Error
                  && (d.rule = Rule.id R.fonts || d.rule = Rule.id R.config))
                !findings)
      in
      if not buildable then finish t0
      else
        (* ── the files: every document of every edition, written, checked and printed ── *)
        let families = T.families theme in
        let embedded = Docx.embed fonts ~families in
        let seller = Option.value i.seller ~default:"" in
        let jobs =
          List.concat_map
            (fun (e : Edition.t) ->
              List.filter_map
                (fun (d : Source.t) -> if d.lang = e.lang then Some (e, d) else None)
                docs)
            editions
        in
        let built =
          Lfm_par.map ~heavy:true par
            (fun ((e : Edition.t), (d : Source.t)) ->
              let metrics = List.assoc e.paper.key metrics in
              let docx = Docx.write ~metrics ~embedded ~pictures ~product:name ~seller d in
              let problems = Package_check.check ~file:d.file docx in
              let printed =
                Print.print ~metrics ~fonts ~pictures ~dir:i.dir ~product:name ~seller d
              in
              (e, d, docx, problems, printed))
            jobs
        in
        let files =
          List.filter_map
            (fun ((e : Edition.t), (d : Source.t), docx, problems, printed) ->
              List.iter add problems;
              match printed with
              | Error why ->
                  add
                    (Rule.at R.layout d.file
                       (Printf.sprintf "%s (%s): lfm could not print it: %s." d.title e.key why)
                       ~fix:"Report it to lfm with the document: this is lfm's fault.");
                  None
              | Ok (b : Lfm_native.Print.book) ->
                  Option.iter
                    (fun m ->
                      add
                        (Rule.at R.layout d.file ~line:1
                           (Printf.sprintf "%s (%s): %s" d.title (Edition.label e) m)
                           ~fix:
                             "Shorten the text, split the document or change its planned pages; a \
                              document that fits the print fits Word, Pages and LibreOffice."))
                    (Print.check d ~paper:e.paper ~pages:b.pages);
                  Some
                    {
                      name = Start.file_name d.title "docx";
                      edition = e;
                      doc = d;
                      docx;
                      pdf = b.pdf;
                      pages = b.pages;
                    })
            built
        in
        (* What lfm dev shows: every document of every edition as Word shows it, fields marked. *)
        let previews =
          List.map
            (fun (f : file) ->
              ( f.edition.key ^ "/" ^ f.doc.key ^ ".html",
                Print.html
                  ~metrics:(List.assoc f.edition.paper.key metrics)
                  ~fonts ~pictures ~highlight:true f.doc ))
            files
        in
        let version = Option.value (str "version") ~default:"" in
        let slug = Start.slug name in
        let start_in = { Start.name; seller; version; docs = docs_cfg; theme; fonts } in
        let of_edition (e : Edition.t) =
          List.filter_map
            (fun (d : Source.t) ->
              if d.lang = e.lang then Some { Start.key = d.key; title = d.title } else None)
            docs
        in
        let guides =
          match
            Start.print ~par ~dir:i.dir ~slug start_in
              (List.map (fun e -> (e, of_edition e)) editions)
          with
          | Ok g -> g
          | Error why ->
              add
                (Rule.at R.layout concept_file
                   ("lfm could not print the start guide: " ^ why ^ ".")
                   ~fix:"Report it to lfm with the documents: this is lfm's fault.");
              []
        in
        let zips =
          List.filter_map
            (fun (e : Edition.t) ->
              let mine = List.filter (fun (f : file) -> f.edition.key = e.key) files in
              let guide =
                List.find_map
                  (fun (g : Start.guide) -> if g.edition.key = e.key then Some g.pdf else None)
                  guides
              in
              match
                Sell.zip ~edition:e
                  ~docx:(List.map (fun (f : file) -> (f.doc.title, f.docx)) mine)
                  ~pdf:(List.map (fun (f : file) -> (f.doc.title, f.pdf)) mine)
                  ~guide ~fonts ~families
              with
              | Ok bytes ->
                  Some
                    {
                      Sell.name = Sell.zip_name ~slug e;
                      edition = e;
                      bytes;
                      documents = List.length mine;
                    }
              | Error why ->
                  add
                    (Rule.at R.source concept_file
                       (Printf.sprintf "The ZIP of %s could not be written: %s." e.key why)
                       ~fix:"Give every document of a language its own title.");
                  None)
            editions
        in
        let by_lang =
          List.map
            (fun l ->
              ( l,
                List.filter_map
                  (fun (d : Source.t) ->
                    if d.lang = l then Some { Start.key = d.key; title = d.title } else None)
                  docs ))
            langs
        in
        (* ── Where they go ── *)
        let facts_in lang =
          let titles =
            List.filter_map
              (fun (d : Source.t) ->
                if d.lang = lang && List.exists (fun (f : file) -> f.doc == d) files then
                  Some d.title
                else None)
              docs
          in
          Sell.facts ~lang ~titles ~families
            (List.filter (fun (e : Edition.t) -> e.lang = lang) editions)
        in
        (* The showcase: a language's first edition, each document's first page; painted once. *)
        let painted = Hashtbl.create 4 in
        let images_in lang =
          match Hashtbl.find_opt painted lang with
          | Some imgs -> imgs
          | None ->
              let eds = List.filter (fun (e : Edition.t) -> e.lang = lang) editions in
              let mine = List.filter (fun (f : file) -> f.edition.lang = lang) files in
              let imgs =
                match eds with
                | [] -> []
                | first :: _ -> (
                    let shots =
                      List.filter_map
                        (fun (f : file) ->
                          if f.edition.key <> first.key then None
                          else
                            (* The first page as a viewer shows it, kept by its PDF. *)
                            let shot () =
                              match Lfm_native.Print.pages ~scale:3. ~format:`Jpeg f.pdf with
                              | Ok ((p : Lfm_native.Print.page) :: _, _) -> Ok p.image
                              | Ok ([], _) -> Error "no page"
                              | Error e -> Error e
                            in
                            match
                              Lfm_deliver.Painted.cached
                                (Lfm_deliver.Painted.key
                                   [
                                     "first page at 3x";
                                     Digest.string f.pdf;
                                     Lfm_native.Image.encoder ();
                                   ])
                                shot
                            with
                            | Ok jpeg ->
                                Some
                                  {
                                    Pictures.title = f.doc.title;
                                    jpeg;
                                    ratio = first.paper.height_mm /. first.paper.width_mm;
                                  }
                            | Error _ -> None)
                        mine
                    in
                    match
                      Pictures.paint (Pictures.plan ~lang ~name ~theme ~fonts ~editions:eds shots)
                    with
                    | Ok imgs -> imgs
                    | Error why ->
                        add
                          (Rule.at Base_rules.internal concept_file
                             ("lfm could not paint the listing images: " ^ why ^ ".")
                             ~fix:"Report it to lfm with the documents: this is lfm's fault.");
                        [])
              in
              Hashtbl.replace painted lang imgs;
              imgs
        in
        let goods =
          let main = if List.mem i.lang langs then i.lang else List.hd langs in
          Sell.goods ~lang:i.lang ~name ~seller ~version ~facts:(facts_in main)
            ~cover:(fun () ->
              match List.find_opt (fun (f : file) -> f.edition.lang = main) files with
              | Some f -> Lfm_deliver.Goods.first_page f.pdf
              | None -> None)
            ~images:(if i.pictured then images_in main else [])
            ~docs:docs_cfg by_lang zips
        in
        let distribution =
          match sell with
          | Shops ->
              let several = List.length langs > 1 in
              List.concat_map
                (fun lang ->
                  let facts = facts_in lang and images = images_in lang in
                  let file, l =
                    Option.value
                      (List.assoc_opt (Lang_tag.primary lang) listings)
                      ~default:(Filename.concat i.dir (SL.file_for ~default:i.lang lang), None)
                  in
                  let out, refused =
                    Sell.package ~file ~name ~listing:l ~facts ~images ~docs:docs_cfg
                      (List.filter (fun (l', _) -> l' = lang) by_lang)
                      (List.filter (fun (z : Sell.download) -> z.edition.lang = lang) zips)
                  in
                  List.iter add refused;
                  List.map (fun (p, b) -> ((if several then lang ^ "/" ^ p else p), b)) out)
                langs
          | _ -> []
        in
        finish { t0 with buildable = true; files; previews; zips; goods = Some goods; distribution }

let memo = Lfm_deliver.Memo.create ()
let make ?par (i : input) = Lfm_deliver.Memo.find_or_make memo i (make_fresh ?par)

let product ?par ?(id = "document") ctx =
  if not (Lfm_deliver.Context.exists ctx id) then None
  else
    let t = make ?par (Lfm_deliver.Context.input ctx id) in
    let stores = Lfm_deliver.Context.in_shops ctx id in
    Some
      (Lfm_deliver.Product.v ctx ~id ~kind:Document
         ~name:(if t.name = "" then "documents" else t.name)
         ~settings:t.settings ?goods:t.goods ~distribution:t.distribution ~previews:t.previews
         ~editions:(List.map (fun (z : Sell.download) -> (z.name, z.documents)) t.zips)
         ?step:
           (if stores && t.files <> [] && t.listing = None then
              Some
                (Printf.sprintf "the files are built: write %s/%s for the shops, then compile"
                   folder Lfm_deliver.Shop_listing.file)
            else None)
         t.findings)

(* ── Tests ── *)

let%fixture in_tree f = Lfm_base.Fs.fixture_tree "testdata" f

let%fixture run ?(config = {|{"path": "s7m2x9q4w8e3r6t5y1u0"}|}) ?edit ?(extra = [])
    ?(seller = Some "Riverside Allotment Society") set =
  in_tree @@ fun () ->
  let src = "testdata/" ^ set in
  let build dir =
    let config = Result.to_option (Lfm_site.Config.parse ~file:"lfm.json" config) in
    make_fresh
      {
        (Lfm_deliver.Context.input (Lfm_deliver.Context.v dir) "document") with
        dir;
        config;
        config_file = "lfm.json";
        seller;
      }
  in
  match (edit, extra) with
  | None, [] -> build src
  | _ ->
      Fs.with_temp_tree "document" @@ fun root ->
      let dir = Filename.concat root folder in
      let write rel text =
        let p = Filename.concat dir rel in
        Fs.write_atomic p text
      in
      List.iter
        (fun rel ->
          let text = Fs.read_exn (Filename.concat src rel) in
          write rel (match edit with Some f -> f rel text | None -> text))
        (Fs.files_under src);
      List.iter (fun (rel, text) -> write rel text) extra;
      build dir

let%fixture show (t : t) =
  List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule ^ ": " ^ d.message) t.findings

let%test
    "the club set checks clean, builds three documents in two editions and ships its download page \
     [budget 2000ms: six documents written, checked and printed, two guides, two ZIPs]" =
  let t = run "club" in
  if show t <> [] then List.iter print_endline (show t);
  show t = []
  && t.buildable
  && List.length t.files = 6
  && List.map (fun (z : Sell.download) -> z.name) t.zips
     = [ "allotment-society-kit-en-letter.zip"; "allotment-society-kit-en-a4.zip" ]
  && t.path = Some "s7m2x9q4w8e3r6t5y1u0"
  && t.goods <> None
  && List.for_all (fun (f : file) -> f.doc.pages = 0 || f.pages = f.doc.pages) t.files

let%test
    "a document may be in some languages only, and each language prints on its own papers [budget \
     1500ms: four documents written, checked and printed]" =
  let edit rel s =
    if rel = "concept.md" then
      s
      |> Text.replace_all ~sub:"| Document | Job |\n| --- | --- |"
           ~by:"| Document | Job | Languages |\n| --- | --- | --- |"
      |> Text.replace_all ~sub:"action points, signatures |" ~by:"action points, signatures | en |"
      |> Text.replace_all ~sub:"competitions, thanks |" ~by:"competitions, thanks | en |"
    else s
  in
  let t =
    run ~config:{|{"path": "s7m2x9q4w8e3r6t5y1u0", "papers": {"en": ["letter"], "de": ["a4"]}}|}
      ~edit
      ~extra:[ ("de/invoice.md", Option.get (Fs.read "testdata/club/en/invoice.md")) ]
      "club"
  in
  List.map (fun (e : Edition.t) -> e.key) t.editions = [ "de-a4"; "en-letter" ]
  && List.length t.files = 4
  && not
       (List.exists
          (fun (d : Diagnostic.t) ->
            Rule_id.to_string d.rule = "document.source"
            || Rule_id.to_string d.rule = "document.concept")
          t.findings)

let%test
    "a picture in a document is read, sized and written into its .docx [budget 1500ms: six \
     documents written, checked and printed]" =
  let png = Option.get (Fs.read "../deck/testdata/briefing/images/escape-plan.png") in
  let edit rel s =
    if rel = "en/invoice.md" then s ^ "\n![The plot map](images/plan.png \"40mm\")\n" else s
  in
  let t = run ~edit ~extra:[ ("images/plan.png", png) ] "club" in
  let source =
    List.filter (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "document.source") t.findings
  in
  source = []
  && List.exists
       (fun (f : file) ->
         f.doc.key = "invoice"
         &&
         match Zip.read f.docx with
         | Ok hs ->
             List.exists
               (fun (h : Zip.header) -> String.starts_with ~prefix:"word/media/" h.name)
               hs
         | Error _ -> false)
       t.files

let%test
    "without a seller name the set is built, and the listing rule says who is missing [budget \
     1500ms: six documents written, checked and printed]" =
  let t = run ~seller:None "club" in
  t.buildable
  && List.exists
       (fun (d : Diagnostic.t) ->
         Rule_id.to_string d.rule = "deliver.seller" && Text.contains d.message "seller.name")
       t.findings

let%test "the plan orders primary and regional matches before extras and reports at their paths" =
  Fs.with_temp_tree "lfm-office-plan" @@ fun dir ->
  let path = Filename.concat dir in
  let row key langs = { Plan.key; langs; job = "job"; line = 1 } in
  let rows = [ row "z" [ "pt" ]; row "a" [ "pt-br" ]; row "other" [ "pt-pt" ]; row "all" [] ] in
  let load () =
    let findings = ref [] in
    let langs, files, errors =
      Lfm_office.Sources.load ~par:Lfm_par.sequential ~kind:Plan.kind ~dir ~source:R.source
        ~concept:R.concept
        ~read:(fun ~key ~lang:_ ~file:_ title -> ((key, title), []))
        ~output:(fun (_, title) -> Some title)
        ~add:(fun d -> findings := d :: !findings)
        rows
    in
    ( langs,
      List.map fst files,
      errors,
      List.rev_map (fun (d : Diagnostic.t) -> (d.location, d.rule, d.message)) !findings )
  in
  let write key title = Fs.write_atomic (path ("pt-br/" ^ key ^ ".md")) title in
  List.iter (fun k -> write k k) [ "all"; "z"; "a" ];
  List.iter (fun d -> Fs.mkdir_p (path d)) [ "fonts"; "images" ];
  let quiet = load () in
  write "extra" "z";
  write "other" "other";
  Fs.rm_rf (path "pt-br/all.md");
  quiet = ([ "pt-br" ], [ "z"; "a"; "all" ], false, [])
  && load ()
     = ( [ "pt-br" ],
         [ "z"; "a"; "extra"; "other" ],
         true,
         [
           (Some (Diagnostic.file (path "pt-br")), Rule.id R.source, "pt-br has no all.md.");
           ( Some (Diagnostic.file (path "pt-br/extra.md")),
             Rule.id R.concept,
             "pt-br/extra.md is not in the concept's Documents table." );
           ( Some (Diagnostic.file (path "pt-br/other.md")),
             Rule.id R.concept,
             "pt-br/other.md is not planned in pt-br: its Languages leave pt-br out." );
           ( Some (Diagnostic.file ~line:1 (path "pt-br/extra.md")),
             Rule.id R.source,
             "extra has the title of z, so both would be one file." );
         ] )

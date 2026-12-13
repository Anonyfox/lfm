open Lfm_base
module R = Document_rules
module C = Lfm_site.Config
module M = Lfm_lang.Markdown
module SL = Lfm_deliver.Shop_listing
module T = Lfm_office.Theme

type input = {
  dir : string;
  config : C.t option;
  config_file : string;
  offers : string list;
  offer : (int * string) option;
  taken : string -> bool;
  lang : string;
  seller : string option;
  copy : Lfm_check.Page.copy option;
}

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
  output : (string * string) list;
  distribution : (string * string) list;
  findings : Diagnostic.t list;
}

let folder = "deliverables/document"
let reserved = [ Lfm_office.Fonts.folder; "images" ]

(* A folder named as a language tag: [en], [de], [pt-br], lowercase. *)
let language name =
  let ok_main s =
    let n = String.length s in
    n >= 2 && n <= 3 && String.for_all (fun c -> c >= 'a' && c <= 'z') s
  in
  match String.split_on_char '-' name with
  | [ l ] -> ok_main l
  | [ l; r ] ->
      ok_main l
      && String.length r >= 2
      && String.length r <= 8
      && String.for_all (fun c -> (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) r
  | _ -> false

let readdir path =
  match Sys.readdir path with
  | a ->
      Array.sort compare a;
      Array.to_list a
  | exception Sys_error _ -> []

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
  let i = match str "language" with Some l when l <> "" -> { i with lang = l } | _ -> i in
  (* ── lfm.json ── *)
  let sell = match str "sell" with Some (("shops" | "bundle") as s) -> s | _ -> "page" in
  let path =
    match i.config with
    | None ->
        add
          (Rule.report R.config
             ~at:(Diagnostic.file ~line:1 i.config_file)
             "deliverables/document exists, but lfm.json has no deliverables.document."
             ~fix:
               (Printf.sprintf
                  {|Add "deliverables": {"document": {"path": "%s"}} to lfm.json; lfm config deliverables.document describes every key.|}
                  (Lfm_deliver.Path.fresh ())));
        None
    | Some _ when sell <> "page" -> None
    | Some _ -> (
        let bad message =
          add
            (Rule.report R.config ~at:(at_key "path") message
               ~fix:
                 (Printf.sprintf
                    "Set deliverables.document.path to \"%s\", and point the checkout's success \
                     URL at it. Anyone who knows the path can download the files."
                    (Lfm_deliver.Path.fresh ())));
          None
        in
        match str "path" with
        | None -> bad "The documents sell on their page but deliverables.document has no path."
        | Some p when not (Lfm_deliver.Path.valid p) ->
            bad
              (Printf.sprintf
                 "deliverables.document.path %s is not an unguessable folder name of at least %d \
                  lowercase letters, digits or single hyphens."
                 (Text.quote p) Lfm_deliver.Path.min_length)
        | Some p when i.taken p ->
            bad
              (Printf.sprintf
                 "deliverables.document.path %s is already a page or folder of the site."
                 (Text.quote p))
        | Some p -> Some p)
  in
  (* The seller names the files' author, the start guide's footer and the shops' seller. *)
  (match i.seller with
  | Some s when String.trim s <> "" -> ()
  | _ when i.config <> None ->
      add
        (Rule.report R.listing
           ~at:(Diagnostic.file ~line:1 i.config_file)
           "lfm.json has no seller.name: the documents, their start guides and the shops name no \
            seller."
           ~fix:
             "Ask the owner for the name they sell under and set \"seller\": {\"name\": \"…\"} in \
              lfm.json.")
  | _ -> ());
  (match str "offer" with
  | Some o when not (List.mem o i.offers) ->
      add
        (Rule.report R.config ~at:(at_key "offer")
           (Printf.sprintf "deliverables.document.offer %s names no offer in offers." (Text.quote o))
           ~fix:"Use the key of the offer that sells the documents.")
  | _ -> ());
  let papers =
    match get "papers" with
    | Some { value = Object m; _ } ->
        List.map
          (fun (lang, (mem : C.member)) ->
            ( lang,
              match mem.v.value with
              | Array vs ->
                  List.filter_map
                    (fun (v : C.t) ->
                      match v.value with
                      | String k when Lfm_office.Paper.find k <> None -> Some k
                      | String k ->
                          add
                            (Rule.report R.config ~at:(C.location v.origin)
                               (Printf.sprintf "deliverables.document.papers.%s names %s." lang
                                  (Text.quote k))
                               ~fix:"Use a4 and letter.");
                          None
                      | _ -> None)
                    vs
              | _ -> [] ))
          m
    | _ -> []
  in
  let docs_cfg =
    match get "docs" with
    | Some { value = Object m; _ } ->
        List.filter_map
          (fun (k, (mem : C.member)) ->
            match mem.v.value with
            | String s ->
                if Start.copy_link s = None then (
                  add
                    (Rule.report R.docs ~at:(C.location mem.v.origin)
                       (Printf.sprintf
                          "deliverables.document.docs %s is not a Google Docs document link."
                          (Text.quote k))
                       ~fix:
                         "Paste the address of the shared Google Docs master, \
                          https://docs.google.com/document/d/…/edit.");
                  None)
                else Some (k, s)
            | _ -> None)
          m
    | _ -> []
  in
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
      output = [];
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
      let text_face = if theme.text = "" then None else Lfm_office.Fonts.regular fonts theme.text in
      let heading_face =
        if theme.heading = "" || theme.heading = theme.text then None
        else Lfm_office.Fonts.regular fonts theme.heading
      in
      (* ── language folders and their documents ── *)
      let entries = readdir i.dir in
      let langs =
        List.filter
          (fun n ->
            let p = Filename.concat i.dir n in
            Sys.is_directory p
            && (not (List.mem n reserved))
            &&
            if language n then true
            else (
              add
                (Rule.at R.source p
                   (Printf.sprintf "The folder %s is no language." (Text.quote n))
                   ~fix:
                     "Name each language folder by its tag (en, de, pt-br) and keep pictures in \
                      images/ and faces in fonts/.");
              false))
          entries
      in
      if langs = [] then
        add
          (Rule.at R.source i.dir "deliverables/document has no language folder."
             ~fix:
               "Write each document as Markdown in a folder per language, such as en/invoice.md \
                and de/invoice.md.");
      (* What each language must hold: every document planned for all languages or for it. *)
      let planned_in lang =
        List.filter_map
          (fun (d : Plan.planned) ->
            if d.langs = [] || List.mem (SL.primary lang) d.langs || List.mem lang d.langs then
              Some d.key
            else None)
          plan.documents
      in
      let all_planned = List.map (fun (d : Plan.planned) -> d.key) plan.documents in
      let wanted =
        List.concat_map
          (fun lang ->
            let dir = Filename.concat i.dir lang in
            let files =
              List.filter_map
                (fun f ->
                  if Filename.check_suffix f ".md" then Some (Filename.chop_suffix f ".md")
                  else None)
                (readdir dir)
            in
            let planned = planned_in lang in
            List.iter
              (fun k ->
                if not (List.mem k files) then
                  add
                    (Rule.at R.source dir
                       (Printf.sprintf "%s has no %s.md." lang k)
                       ~fix:
                         "Every language needs every document of the concept; translate it, or \
                          plan it out of the concept."))
              planned;
            let unplanned = List.filter (fun k -> not (List.mem k planned)) files in
            List.iter
              (fun k ->
                add
                  (Rule.at R.concept
                     (Filename.concat dir (k ^ ".md"))
                     (if List.mem k all_planned then
                        Printf.sprintf "%s/%s.md is not planned in %s: its Languages leave %s out."
                          lang k lang lang
                      else Printf.sprintf "%s/%s.md is not in the concept's Documents table." lang k)
                     ~fix:
                       "Plan every document in the concept with the languages it is in, or remove \
                        the file."))
              unplanned;
            List.map
              (fun k -> (lang, k))
              (List.filter (fun k -> List.mem k files) planned @ unplanned))
          langs
      in
      let docs =
        Lfm_par.map par
          (fun (lang, key) ->
            let file = Filename.concat (Filename.concat i.dir lang) (key ^ ".md") in
            match Fs.read file with
            | None -> Error file
            | Some text -> Ok (Source.read ~key ~lang ~file text))
          wanted
      in
      let source_errors = ref false in
      let docs =
        List.filter_map
          (function
            | Error file ->
                source_errors := true;
                add
                  (Rule.at R.source file "The file cannot be read."
                     ~fix:"Make the file readable inside the project.");
                None
            | Ok ((d : Source.t), problems) ->
                List.iter
                  (fun (p : M.problem) ->
                    source_errors := true;
                    add (Rule.at R.source d.file ~line:p.line p.message ~fix:p.hint))
                  problems;
                Some d)
          docs
      in
      (* Two documents of one language with one title would be one file in the ZIP. *)
      List.iter
        (fun lang ->
          let seen = Hashtbl.create 8 in
          List.iter
            (fun (d : Source.t) ->
              if d.lang = lang && d.title <> "" then (
                let f = Start.file_name d.title "docx" in
                (match Hashtbl.find_opt seen f with
                | Some (o : Source.t) ->
                    source_errors := true;
                    add
                      (Rule.at R.source d.file ~line:1
                         (Printf.sprintf "%s has the title of %s, so both would be one file." d.key
                            o.key)
                         ~fix:"Give every document of a language its own title.")
                | None -> ());
                Hashtbl.replace seen f d))
            docs)
        langs;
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
      let listing_of lang ~offer =
        let f = SL.file_for ~default:i.lang lang in
        let path = Filename.concat i.dir f in
        Option.map
          (fun text ->
            let l, fs = SL.check ~lang ?copy:i.copy ~file:path ~offer text in
            let format = Rule.id Lfm_deliver.Deliver_rules.listing in
            List.iter
              (fun (d : Diagnostic.t) ->
                add
                  (if d.rule = format then
                     { d with rule = Rule.id R.listing; severity = Rule.severity R.listing }
                   else d))
              fs;
            (path, l))
          (Fs.read path)
      in
      let listing = listing_of i.lang ~offer:i.offer in
      let t0 =
        {
          none with
          name;
          editions;
          documents = List.length plan.documents;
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
                    (Rule.at R.channels concept_file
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
        let output, distribution =
          match (sell, path) with
          | "page", Some p ->
              let page = Sell.page ~lang:i.lang ~name ~seller ~docs:docs_cfg by_lang zips in
              ( (p ^ "/index.html", page)
                :: List.map (fun (z : Sell.download) -> (p ^ "/" ^ z.name, z.bytes)) zips,
                [] )
          | "shops", _ ->
              let several = List.length langs > 1 in
              ( [],
                List.concat_map
                  (fun lang ->
                    let eds = List.filter (fun (e : Edition.t) -> e.lang = lang) editions in
                    let mine = List.filter (fun (f : file) -> f.edition.lang = lang) files in
                    let titles =
                      List.sort_uniq compare (List.map (fun (f : file) -> f.doc.title) mine)
                    in
                    let titles =
                      List.filter_map
                        (fun (d : Source.t) ->
                          if d.lang = lang && List.mem d.title titles then Some d.title else None)
                        docs
                    in
                    let facts = Sell.facts ~lang ~titles ~families eds in
                    (* The showcase: the language's first edition, each document's first page. *)
                    let images =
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
                            Pictures.paint
                              (Pictures.plan ~lang ~name ~theme ~fonts ~editions:eds shots)
                          with
                          | Ok imgs -> imgs
                          | Error why ->
                              add
                                (Rule.at R.channels concept_file
                                   ("lfm could not paint the listing images: " ^ why ^ ".")
                                   ~fix:"Report it to lfm with the documents: this is lfm's fault.");
                              [])
                    in
                    let file, l =
                      match
                        if lang = SL.primary i.lang then listing else listing_of lang ~offer:None
                      with
                      | Some (f, l) -> (f, Some l)
                      | None -> (Filename.concat i.dir (SL.file_for ~default:i.lang lang), None)
                    in
                    let out, refused =
                      Sell.package ~file ~name ~listing:l ~facts ~images ~docs:docs_cfg
                        (List.filter (fun (l', _) -> l' = lang) by_lang)
                        (List.filter (fun (z : Sell.download) -> z.edition.lang = lang) zips)
                    in
                    List.iter add refused;
                    List.map (fun (p, b) -> ((if several then lang ^ "/" ^ p else p), b)) out)
                  langs )
          | _ -> ([], [])
        in
        finish { t0 with buildable = true; files; previews; zips; output; distribution }

(* What a set of documents is made from, as one digest: its folder's files and its config. *)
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
         i.lang,
         i.seller,
         i.copy,
         files )
       [])

(* Each set's last result in this process, by folder: an unchanged set answers at once in lfm dev
   and the agent's hook. The path check depends on the site, so it runs again. *)
let memo : (string, Digest.t * t) Hashtbl.t = Hashtbl.create 8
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

let%fixture run ?(config = {|{"path": "s7m2x9q4w8e3r6t5y1u0"}|}) ?(edit = fun _ s -> s)
    ?(extra = []) ?(seller = Some "Riverside Allotment Society") set =
  Lfm_testkit.with_temp_dir "document" (fun root ->
      let dir = Filename.concat root folder in
      let src = "testdata/" ^ set in
      List.iter
        (fun rel ->
          match Fs.read (Filename.concat src rel) with
          | Some s ->
              let p = Filename.concat dir rel in
              Fs.mkdir_p (Filename.dirname p);
              Fs.write_atomic p (edit rel s)
          | None -> ())
        (Fs.files_under src);
      List.iter
        (fun (rel, text) ->
          let p = Filename.concat dir rel in
          Fs.mkdir_p (Filename.dirname p);
          Fs.write_atomic p text)
        extra;
      let config = Result.to_option (C.parse ~file:"lfm.json" config) in
      make_fresh
        {
          dir;
          config;
          config_file = "lfm.json";
          offers = [];
          offer = None;
          taken = (fun _ -> false);
          lang = "en";
          seller;
          copy = None;
        })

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
  && List.mem_assoc "s7m2x9q4w8e3r6t5y1u0/index.html" t.output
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
         Rule_id.to_string d.rule = "document.listing" && Text.contains d.message "seller.name")
       t.findings

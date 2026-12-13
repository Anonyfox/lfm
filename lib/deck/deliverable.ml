open Lfm_base
module R = Deck_rules
module C = Lfm_site.Config
module M = Lfm_lang.Markdown
module SL = Lfm_deliver.Shop_listing
module T = Lfm_office.Theme
module Paper = Lfm_office.Paper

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

type file = { name : string; lang : string; deck : Source.t; pptx : string; prints : Prints.t }

type t = {
  name : string;
  plan : Plan.t option;
  buildable : bool;
  langs : string list;
  papers : (string * Paper.t list) list;
  decks : int;
  slides : int;
  minutes : int;
  quizzes : int;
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

let folder = "deliverables/deck"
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

let fault = "Report it to lfm with the decks: this is lfm's fault."

(* A language's listing images from its own decks: every cover, the first notes page, the first
   quiz sheet's first page, each page kept by its PDF. *)
let images ~lang ~name ~theme ~fonts ~papers (mine : file list) =
  let w = Wording.for_lang lang in
  let (paper : Paper.t) = List.hd (List.assoc lang papers) in
  let ratio = paper.height_mm /. paper.width_mm in
  let shots =
    List.map
      (fun (f : file) ->
        let d = Start.deck f.deck in
        {
          Pictures.title = d.title;
          facts =
            Wording.facts w ~slides:d.slides ~minutes:d.minutes ~notes:d.notes
              ~questions:d.questions ~attendance:d.attendance;
          cover = f.prints.slide_shot;
        })
      mine
  in
  let notes =
    List.find_map
      (fun (f : file) ->
        if f.prints.notes_shot = "" then None
        else Some { Pictures.jpeg = f.prints.notes_shot; ratio })
      mine
  in
  let quiz =
    List.find_map
      (fun (f : file) ->
        match f.prints.quiz with
        | [] -> None
        | ((p : Paper.t), (pdf : Prints.pdf)) :: _ -> (
            let first () =
              match Lfm_native.Print.pages ~format:`Jpeg pdf.bytes with
              | Ok ((pg : Lfm_native.Print.page) :: _, _) -> Ok pg.image
              | Ok ([], _) -> Error "no page"
              | Error e -> Error e
            in
            match
              Lfm_deliver.Painted.cached
                (Lfm_deliver.Painted.key
                   [
                     "quiz sheet's first page"; Digest.string pdf.bytes; Lfm_native.Image.encoder ();
                   ])
                first
            with
            | Ok jpeg -> Some { Pictures.jpeg; ratio = p.height_mm /. p.width_mm }
            | Error _ -> None))
      mine
  in
  Pictures.paint (Pictures.plan ~lang ~name ~theme ~fonts ~langs:[ lang ] ~notes ~quiz shots)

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
             "deliverables/deck exists, but lfm.json has no deliverables.deck."
             ~fix:
               (Printf.sprintf
                  {|Add "deliverables": {"deck": {"path": "%s"}} to lfm.json; lfm config deliverables.deck describes every key.|}
                  (Lfm_deliver.Path.fresh ())));
        None
    | Some _ when sell <> "page" -> None
    | Some _ -> (
        let bad message =
          add
            (Rule.report R.config ~at:(at_key "path") message
               ~fix:
                 (Printf.sprintf
                    "Set deliverables.deck.path to \"%s\", and point the checkout's success URL at \
                     it. Anyone who knows the path can download the files."
                    (Lfm_deliver.Path.fresh ())));
          None
        in
        match str "path" with
        | None -> bad "The decks sell on their page but deliverables.deck has no path."
        | Some p when not (Lfm_deliver.Path.valid p) ->
            bad
              (Printf.sprintf
                 "deliverables.deck.path %s is not an unguessable folder name of at least %d \
                  lowercase letters, digits or single hyphens."
                 (Text.quote p) Lfm_deliver.Path.min_length)
        | Some p when i.taken p ->
            bad
              (Printf.sprintf "deliverables.deck.path %s is already a page or folder of the site."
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
           "lfm.json has no seller.name: the decks, their start guides and the shops name no \
            seller."
           ~fix:
             "Ask the owner for the name they sell under and set \"seller\": {\"name\": \"…\"} in \
              lfm.json.")
  | _ -> ());
  (match str "offer" with
  | Some o when not (List.mem o i.offers) ->
      add
        (Rule.report R.config ~at:(at_key "offer")
           (Printf.sprintf "deliverables.deck.offer %s names no offer in offers." (Text.quote o))
           ~fix:"Use the key of the offer that sells the decks.")
  | _ -> ());
  let papers_cfg =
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
                      | String k when Paper.find k <> None -> Some k
                      | String k ->
                          add
                            (Rule.report R.config ~at:(C.location v.origin)
                               (Printf.sprintf "deliverables.deck.papers.%s names %s." lang
                                  (Text.quote k))
                               ~fix:"Use a4 and letter.");
                          None
                      | _ -> None)
                    vs
              | _ -> [] ))
          m
    | _ -> []
  in
  let slides_cfg =
    match get "slides" with
    | Some { value = Object m; _ } ->
        List.filter_map
          (fun (k, (mem : C.member)) ->
            match mem.v.value with
            | String s ->
                if Start.copy_link s = None then (
                  add
                    (Rule.report R.slides ~at:(C.location mem.v.origin)
                       (Printf.sprintf "deliverables.deck.slides %s is not a Google Slides link."
                          (Text.quote k))
                       ~fix:
                         "Paste the address of the shared Google Slides master, \
                          https://docs.google.com/presentation/d/…/edit.");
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
      langs = [];
      papers = [];
      decks = 0;
      slides = 0;
      minutes = 0;
      quizzes = 0;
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
        (Rule.at R.source concept_file "deliverables/deck has no concept.md."
           ~fix:
             "Write the concept first: buyer, promise, decks and look, as the lfm-deck skill shows.");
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
      (* ── language folders and their decks ── *)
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
          (readdir i.dir)
      in
      if langs = [] then
        add
          (Rule.at R.source i.dir "deliverables/deck has no language folder."
             ~fix:
               "Write each deck as Markdown in a folder per language, such as en/briefing.md and \
                de/briefing.md.");
      (* What each language must hold: every deck planned for all languages or for it. *)
      let planned_in lang =
        List.filter_map
          (fun (d : Plan.planned) ->
            if d.langs = [] || List.mem (SL.primary lang) d.langs || List.mem lang d.langs then
              Some d.key
            else None)
          plan.decks
      in
      let all_planned = List.map (fun (d : Plan.planned) -> d.key) plan.decks in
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
                         "Every language needs every deck of the concept; translate it slide for \
                          slide, or plan it out of the concept."))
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
                      else Printf.sprintf "%s/%s.md is not in the concept's Decks table." lang k)
                     ~fix:
                       "Plan every deck in the concept with the languages it is in, or remove the \
                        file."))
              unplanned;
            List.map
              (fun k -> (lang, k))
              (List.filter (fun k -> List.mem k files) planned @ unplanned))
          langs
      in
      let read =
        Lfm_par.map par
          (fun (lang, key) ->
            let file = Filename.concat (Filename.concat i.dir lang) (key ^ ".md") in
            match Fs.read file with
            | None -> Error file
            | Some text -> Ok (Source.read ~key ~lang ~file text))
          wanted
      in
      let source_errors = ref false in
      let decks =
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
          read
      in
      (* Two decks of one language with one title would be one file in the ZIP. *)
      List.iter
        (fun lang ->
          let seen = Hashtbl.create 8 in
          List.iter
            (fun (d : Source.t) ->
              if d.lang = lang && d.title <> "" then (
                let f = Start.file_name d.title "pptx" in
                (match Hashtbl.find_opt seen f with
                | Some (o : Source.t) ->
                    source_errors := true;
                    add
                      (Rule.at R.source d.file ~line:1
                         (Printf.sprintf "%s has the title of %s, so both would be one file." d.key
                            o.key)
                         ~fix:"Give every deck of a language its own title.")
                | None -> ());
                Hashtbl.replace seen f d))
            decks)
        langs;
      (* ── pictures ── *)
      let pictures, picture_problems =
        Lfm_office.Images.load ~dir:i.dir ~shown:folder
          (List.concat_map
             (fun (d : Source.t) ->
               let out = ref [] in
               List.iter
                 (fun (s : Slide.t) ->
                   Source.walk
                     (fun b ->
                       match b.kind with
                       | M.Image { src; _ } -> out := (d, b.line, src) :: !out
                       | _ -> ())
                     (s.body @ s.notes))
                 d.slides;
               List.rev !out)
             decks)
      in
      List.iter
        (fun ((d : Source.t), line, m, fix) ->
          source_errors := true;
          add (Rule.at R.source d.file ~line m ~fix))
        picture_problems;
      (* ── the design and the checks ── *)
      let design =
        Design.make theme ~text:text_face
          ~heading:(match heading_face with Some _ -> heading_face | None -> text_face)
      in
      List.iter add (Checks.theme theme ~concept:concept_file ~line:plan.look_line);
      List.iter
        (fun (d : Source.t) ->
          List.iter add (Checks.design d ~design ~pictures);
          List.iter add (Checks.content d);
          List.iter add (Checks.coverage d ~text:text_face ~heading:heading_face);
          List.iter add
            (Lfm_deliver.Meta.findings ~lang:d.lang
               ~about_ai:(Lfm_lang.Leak.names_ai ~lang:d.lang name)
               ~what:"The deck"
               (List.map (fun (line, t) -> (Diagnostic.file ~line d.file, t)) (Source.texts d))))
        decks;
      List.iter add (Checks.translations decks);
      let linked = List.length slides_cfg in
      List.iter
        (fun (k, _) ->
          if not (List.exists (fun (d : Source.t) -> d.lang ^ "/" ^ d.key = k) decks) then
            add
              (Rule.report R.slides ~at:(at_key "slides")
                 (Printf.sprintf "deliverables.deck.slides %s names no deck of the set."
                    (Text.quote k))
                 ~fix:
                   "Key each master by its language folder and file name, such as \"en/briefing\"."))
        slides_cfg;
      (* ── papers by language: those lfm.json names, else the language's own ── *)
      let papers =
        List.map
          (fun lang ->
            let found keys =
              List.fold_left
                (fun acc k ->
                  match Paper.find k with
                  | Some p when not (List.exists (fun (q : Paper.t) -> q.key = p.key) acc) ->
                      acc @ [ p ]
                  | _ -> acc)
                [] keys
            in
            ( lang,
              match found (Option.value (List.assoc_opt lang papers_cfg) ~default:[]) with
              | [] -> found (Paper.defaults lang)
              | ps -> ps ))
          langs
      in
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
      let first =
        match langs with [] -> [] | l :: _ -> List.filter (fun (d : Source.t) -> d.lang = l) decks
      in
      let sum f = List.fold_left (fun n d -> n + f d) 0 first in
      let t0 =
        {
          none with
          name;
          langs;
          papers;
          decks = List.length first;
          slides = sum (fun (d : Source.t) -> List.length d.slides);
          minutes = sum (fun (d : Source.t) -> d.minutes);
          quizzes = sum Source.quizzes;
          linked;
          listing = Option.map snd listing;
        }
      in
      let buildable =
        (not !source_errors) && text_face <> None && langs <> [] && decks <> []
        && not
             (List.exists
                (fun (d : Diagnostic.t) ->
                  d.severity = Severity.Error
                  && (d.rule = Rule.id R.fonts || d.rule = Rule.id R.config))
                !findings)
      in
      if not buildable then finish t0
      else
        (* ── the files: every deck laid out once, written, checked and printed ── *)
        let families = T.families theme in
        let embedded = Pptx.embed fonts ~families in
        let ctx = { Slide_html.design; fonts; pictures } in
        let seller = Option.value i.seller ~default:"" in
        (* Each deck laid out, written and checked on its own domain; then every print of every
           deck as one list of jobs, so a deck's slides, notes and quiz sheets print side by side. *)
        let laid =
          Lfm_par.map ~heavy:true par
            (fun (d : Source.t) ->
              let ps = List.assoc d.lang papers in
              match Fit.layout ctx ~papers:ps ~lang:d.lang d.slides with
              | Error why -> (d, Error ("lfm could not lay it out: " ^ why))
              | Ok geometry ->
                  let pptx =
                    Pptx.write ~ctx ~embedded ~geometry ~paper:(List.hd ps) ~lang:d.lang
                      ~title:d.title ~product:name ~seller d.slides
                  in
                  (d, Ok (geometry, pptx, Pptx.check ~rule:R.package ~file:d.file pptx)))
            decks
        in
        let printed =
          Prints.make_all ~par ctx
            (List.filter_map
               (fun ((d : Source.t), r) ->
                 match r with
                 | Ok _ ->
                     Some
                       ( d,
                         {
                           Prints.dir = i.dir;
                           lang = d.lang;
                           title = d.title;
                           author = seller;
                           papers = List.assoc d.lang papers;
                           attendance = d.attendance;
                           shown = d.slides;
                         } )
                 | Error _ -> None)
               laid)
        in
        let built =
          List.map
            (fun ((d : Source.t), r) ->
              match r with
              | Error why -> (d, Error why)
              | Ok (geometry, pptx, problems) -> (
                  match List.assq_opt d printed with
                  | Some (Ok prints) -> (d, Ok (geometry, pptx, problems, prints))
                  | Some (Error why) -> (d, Error ("lfm could not print it: " ^ why))
                  | None -> (d, Error "lfm could not print it")))
            laid
        in
        let line_of (d : Source.t) n =
          match List.find_opt (fun (s : Slide.t) -> s.n = n) d.slides with
          | Some s -> s.line
          | None -> 1
        in
        let files =
          List.filter_map
            (fun ((d : Source.t), r) ->
              match r with
              | Error why ->
                  add
                    (Rule.at R.layout d.file ~line:1
                       (Printf.sprintf "%s (%s): %s." d.title d.lang why)
                       ~fix:fault);
                  None
              | Ok ((geometry : Fit.t), pptx, problems, prints) ->
                  List.iter
                    (fun (o : Fit.over) ->
                      let n = match o with Lines { slide; _ } | Box { slide; _ } -> slide in
                      add
                        (Rule.at R.design d.file ~line:(line_of d n) (Fit.message o)
                           ~fix:
                             (match o with
                             | Lines _ ->
                                 "Shorten the title; say the rest on the slide or in the notes."
                             | Box { part = Notes _; _ } ->
                                 "Shorten the notes to what the presenter needs on the page, or \
                                  split the slide."
                             | Box _ ->
                                 "Cut the text to what the audience must read, move detail into \
                                  ::: notes, or split the slide.")))
                    geometry.overs;
                  List.iter add problems;
                  List.iter
                    (fun m ->
                      add
                        (Rule.at R.layout d.file ~line:1
                           (Printf.sprintf "%s (%s): %s" d.title (String.uppercase_ascii d.lang) m)
                           ~fix:fault))
                    (Prints.problems prints ~slides:(List.length d.slides));
                  Some
                    { name = Start.file_name d.title "pptx"; lang = d.lang; deck = d; pptx; prints })
            built
        in
        (* What lfm dev shows: every deck of every language, each slide beside its notes. *)
        let previews =
          List.map
            (fun (f : file) ->
              ( f.lang ^ "/" ^ f.deck.key ^ ".html",
                Prints.preview ctx ~lang:f.lang ~title:f.deck.title f.deck.slides ))
            files
        in
        let version = Option.value (str "version") ~default:"" in
        let slug = Start.slug name in
        let start_in = { Start.name; seller; version; slides = slides_cfg; theme; fonts } in
        let decks_of lang =
          List.filter_map
            (fun (d : Source.t) -> if d.lang = lang then Some (Start.deck d) else None)
            decks
        in
        let guides =
          match
            Start.print ~par ~dir:i.dir ~slug start_in
              (List.map (fun l -> (l, List.hd (List.assoc l papers), decks_of l)) langs)
          with
          | Ok g -> g
          | Error why ->
              add
                (Rule.at R.layout concept_file
                   ("lfm could not print the start guide: " ^ why ^ ".")
                   ~fix:fault);
              []
        in
        let zips =
          List.filter_map
            (fun lang ->
              let mine = List.filter (fun (f : file) -> f.lang = lang) files in
              let guide =
                List.find_map
                  (fun (g : Start.guide) -> if g.lang = lang then Some g.pdf else None)
                  guides
              in
              match
                Sell.zip ~lang
                  ~pptx:(List.map (fun (f : file) -> (f.deck.title, f.pptx)) mine)
                  ~pdf:
                    (List.concat_map
                       (fun (f : file) -> Sell.prints ~lang ~title:f.deck.title f.prints)
                       mine)
                  ~guide ~fonts ~families
              with
              | Ok bytes ->
                  Some
                    { Sell.name = Sell.zip_name ~slug lang; lang; bytes; decks = List.length mine }
              | Error why ->
                  add
                    (Rule.at R.channels concept_file
                       (Printf.sprintf "The ZIP of %s could not be written: %s" lang why)
                       ~fix:"Give every deck of a language its own title.");
                  None)
            langs
        in
        let by_lang = List.map (fun l -> (l, decks_of l)) langs in
        (* ── Where they go ── *)
        let output, distribution =
          match (sell, path) with
          | "page", Some p ->
              let page = Sell.page ~lang:i.lang ~name ~seller ~slides:slides_cfg by_lang zips in
              ( (p ^ "/index.html", page)
                :: List.map (fun (z : Sell.download) -> (p ^ "/" ^ z.name, z.bytes)) zips,
                [] )
          | "shops", _ ->
              let several = List.length langs > 1 in
              ( [],
                List.concat_map
                  (fun lang ->
                    let mine = List.filter (fun (f : file) -> f.lang = lang) files in
                    let shown = List.map (fun (f : file) -> Start.deck f.deck) mine in
                    let facts = Sell.facts ~lang ~decks:shown ~families ~langs:[ lang ] in
                    let images = images ~lang ~name ~theme ~fonts ~papers mine in
                    let images =
                      match images with
                      | Ok imgs -> imgs
                      | Error why ->
                          add
                            (Rule.at R.channels concept_file
                               ("lfm could not paint the listing images: " ^ why ^ ".")
                               ~fix:fault);
                          []
                    in
                    let file, l =
                      match
                        if lang = SL.primary i.lang then listing else listing_of lang ~offer:None
                      with
                      | Some (f, l) -> (f, Some l)
                      | None -> (Filename.concat i.dir (SL.file_for ~default:i.lang lang), None)
                    in
                    let out, refused =
                      Sell.package ~file ~name ~listing:l ~facts ~images ~slides:slides_cfg
                        (List.filter (fun (l', _) -> l' = lang) by_lang)
                        (List.filter (fun (z : Sell.download) -> z.lang = lang) zips)
                    in
                    List.iter add refused;
                    List.map (fun (p, b) -> ((if several then lang ^ "/" ^ p else p), b)) out)
                  langs )
          | _ -> ([], [])
        in
        finish { t0 with buildable = true; files; previews; zips; output; distribution }

(* What a set of decks is made from, as one digest: its folder's files and its config. *)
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

let%fixture run ?(config = {|{"path": "s7m2x9q4w8e3r6t5y1u0"}|}) ?(edit = fun _ s -> s) set =
  Lfm_testkit.with_temp_dir "deck" (fun root ->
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
          seller = Some "Riverside Press";
          copy = None;
        })

let%fixture show (t : t) =
  List.map
    (fun (d : Diagnostic.t) ->
      let at =
        match d.location with
        | Some { file; at = Some { line; _ } } ->
            Printf.sprintf "%s:%d" (Filename.basename file) line
        | Some { file; at = None } -> Filename.basename file
        | None -> ""
      in
      Rule_id.to_string d.rule ^ " " ^ at ^ ": " ^ d.message)
    t.findings

let%test
    "the briefing checks clean, builds both languages' ZIPs and ships its download page, the same \
     bytes twice [budget 6000ms: two decks laid out, written, checked and printed with notes and \
     quiz sheets on three papers, two guides, two ZIPs, all twice]" =
  let t = run "briefing" and again = run "briefing" in
  if show t <> [] then List.iter print_endline (show t);
  let zip lang = List.find (fun (z : Sell.download) -> z.lang = lang) t.zips in
  let names lang =
    match Zip.read (zip lang).bytes with
    | Ok hs -> List.map (fun (h : Zip.header) -> h.name) hs
    | Error _ -> []
  in
  show t = []
  && t.buildable
  && t.langs = [ "de"; "en" ]
  && List.length t.files = 2
  && List.map (fun (z : Sell.download) -> z.name) t.zips
     = [ "fire-safety-briefing-de.zip"; "fire-safety-briefing-en.zip" ]
  && List.mem "Fire Safety Briefing.pptx" (names "en")
  && List.mem "PDF/Fire Safety Briefing - Notes (A4).pdf" (names "en")
  && List.mem "PDF/Fire Safety Briefing - Quiz (US Letter).pdf" (names "en")
  && List.mem "Start here.pdf" (names "en")
  && List.mem "Schriften/OFL.txt" (names "de")
  && List.mem "Hier starten.pdf" (names "de")
  && List.mem_assoc "s7m2x9q4w8e3r6t5y1u0/index.html" t.output
  && List.mem_assoc "s7m2x9q4w8e3r6t5y1u0/fire-safety-briefing-en.zip" t.output
  && List.mem_assoc "en/briefing.html" t.previews
  && t.output = again.output

let%test
    "sold in shops: a package per language with its ZIP and listing images from the real slides \
     [budget 6000ms: two decks built and printed, six 3000 x 2250 images painted]" =
  let t = run ~config:{|{"sell": "shops"}|} "briefing" in
  if show t <> [] then List.iter print_endline (show t);
  let files = List.map fst t.distribution in
  Sys.getenv_opt "LFM_KEEP_PICTURES"
  |> Option.iter (fun d ->
      List.iter
        (fun (p, b) ->
          if Filename.check_suffix p ".jpg" then
            Fs.write_atomic (Filename.concat d (String.map (function '/' -> '_' | c -> c) p)) b)
        t.distribution);
  show t = []
  && t.output = []
  && List.for_all
       (fun f -> List.mem f files)
       [
         "en/fire-safety-briefing-en.zip";
         "en/images/01-fire-safety-briefing.jpg";
         "en/images/02-fire-safety-briefing-notes.jpg";
         "en/images/03-works-with.jpg";
         "de/images/01-brandschutzunterweisung.jpg";
         "de/README.md";
       ]

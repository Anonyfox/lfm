open Lfm_base

type pdf = {
  edition : Edition.t;
  file : string;
  bytes : string;
  pages : int;
  previews : (int * string) list;
}

type t = {
  built : Build.t;
  laid : Layout.laid list;
  pdfs : pdf list;
  listing : Listing.image list;
  findings : Diagnostic.t list;
}

(* How the PDF writer begins a PDF/UA-1 refusal (native/rust/src/pdf.rs): the template's to fix. *)
let accessible = "the PDF is not accessible"

(* Listing images from the printed editions' page images. *)
let listing_images ~file ~files ~lang ~dir (built : Build.t) pdfs =
  let first = List.hd built.editions in
  let of_edition (e : Build.edition) = List.find (fun (p : pdf) -> p.edition == e.edition) pdfs in
  let covers =
    List.filter_map
      (fun (e : Build.edition) ->
        let first_of =
          List.find
            (fun (o : Build.edition) -> o.edition.paper.key = e.edition.paper.key)
            built.editions
        in
        if first_of != e then None
        else Option.map (fun j -> (e.edition.paper, j)) (List.assoc_opt 0 (of_edition e).previews))
      built.editions
  in
  match
    Listing.make ~lang
      ~css:(Fs.read (Filename.concat dir "printable.css"))
      ~files
      ~first:(first, (of_edition first).previews)
      ~covers
  with
  | Ok images -> (images, [])
  | Error why ->
      ( [],
        [
          Rule.at Printable_rules.proof file
            ("lfm could not paint the listing images: " ^ why ^ ".")
            ~fix:"Report it to lfm with the printable: this is lfm's fault, not the template's.";
        ] )

let slug = Slug.make ~max:60 ~fallback:"printable"

(* How much of a page may differ between the PDF and the layout: anti-aliasing is averaged away
   before counting, so this is real difference. *)
let proof_tolerance = 0.002

(* Every edition printed, paper by paper, and proven. *)
let print ~file ~files ~lang ~seller ~listing (built : Build.t) =
  (* The pages listing images show: the first edition's, and each other paper's cover (from that
     paper's first edition). *)
  let first_of (e : Build.edition) =
    List.find (fun (o : Build.edition) -> o.edition.paper.key = e.edition.paper.key) built.editions
  in
  let wanted (e : Build.edition) =
    if not listing then []
    else if e == List.hd built.editions then Listing.shown e
    else if first_of e == e then [ 0 ]
    else []
  in
  let papers =
    List.sort_uniq compare
      (List.map (fun (e : Build.edition) -> e.edition.paper.key) built.editions)
  in
  let results =
    List.map
      (fun key ->
        let es =
          List.filter (fun (e : Build.edition) -> e.edition.paper.key = key) built.editions
        in
        let p = (List.hd es).edition.paper in
        let paper =
          {
            Lfm_native.Print.px =
              ( int_of_float (Float.ceil (p.width *. Paper_checks.px_per_mm)),
                int_of_float (Float.ceil (p.height *. Paper_checks.px_per_mm)) );
            pt = (p.width *. 72. /. 25.4, p.height *. 72. /. 25.4);
          }
        in
        let docs =
          List.map
            (fun (e : Build.edition) ->
              ( e,
                {
                  Lfm_native.Print.html = Html.to_string e.document;
                  base = Layout.origin;
                  title = built.name;
                  lang;
                  author = Option.value ~default:"" seller;
                  subject = (match built.version with Some v -> "Version " ^ v | None -> "");
                  outline =
                    List.filter_map
                      (fun (pg : Build.page) -> Option.map (fun n -> (n, pg.number - 1)) pg.part)
                      e.pages;
                  previews = wanted e;
                } ))
            es
        in
        Lfm_native.Print.pdf
          ~preview_scale:(Listing.preview_scale ~page_height:(float_of_int (snd paper.px)))
          ~files:(List.map fst files) ~paper docs)
      papers
  in
  let fail why =
    ( [],
      [
        (if String.starts_with ~prefix:accessible why then
           Rule.at Printable_rules.proof file
             (String.capitalize_ascii why ^ ".")
             ~fix:
               "Fix what it names in the template: a font that has every character it sets, text \
                in every heading and link, alternative text on every meaningful image."
         else
           Rule.at Printable_rules.proof file
             ("lfm could not write the PDF: " ^ why ^ ".")
             ~fix:"Report it to lfm with the printable: this is lfm's fault, not the template's.");
      ] )
  in
  match List.find_map (function Error e -> Some e | Ok _ -> None) results with
  | Some e -> fail e
  | None -> (
      let each = List.concat_map (function Ok l -> l | Error _ -> []) results in
      match List.find_map (fun (_, r) -> match r with Error e -> Some e | Ok _ -> None) each with
      | Some e -> fail e
      | None ->
          let pdfs, found =
            List.split
              (List.map
                 (fun ((e : Build.edition), r) ->
                   let (p : Lfm_native.Print.printed) = Result.get_ok r in
                   let worst =
                     List.mapi (fun k s -> (s, k + 1)) p.proof
                     |> List.filter (fun (s, _) -> s > proof_tolerance)
                   in
                   ( {
                       edition = e.edition;
                       file = slug built.name ^ "-" ^ e.edition.key ^ ".pdf";
                       bytes = p.pdf;
                       pages = p.pages;
                       previews = p.previews;
                     },
                     List.map
                       (fun id ->
                         Rule.at Printable_rules.refs file
                           (Printf.sprintf "The PDF has no place to link #%s to." id)
                           ~fix:
                             "Give the id to an element that prints, or report it to lfm with the \
                              printable.")
                       (List.sort_uniq compare p.unlinked)
                     @
                     if worst = [] then []
                     else
                       [
                         Rule.at Printable_rules.proof file
                           (Printf.sprintf
                              "The PDF shows %s otherwise than it was checked (up to %.1f %% of a \
                               page)."
                              (Lfm_check.Ctx.pages_text (List.map snd worst))
                              (100. *. List.fold_left (fun a (s, _) -> Float.max a s) 0. worst))
                           ~fix:
                             "Do without filters, masks and background patterns on those pages, or \
                              report it to lfm with the printable.";
                       ] ))
                 each)
          in
          (pdfs, Build.merge (List.map (fun (p : pdf) -> p.edition) pdfs) found))

(* What the editions' pages say together: how many to cut out, and whether variants of one paper
   have the same pages. *)
let across ~file (editions : Build.edition list) =
  let cut =
    List.filter_map
      (fun (e : Build.edition) ->
        let cuts = List.filter (fun (p : Build.page) -> p.cut) e.pages in
        if List.length cuts <= 4 then None
        else
          let at = (List.hd cuts).at in
          let message =
            Printf.sprintf "%d pages are to be cut out; buyers manage four." (List.length cuts)
          and fix = "Combine them, or make some pages to fill in instead." in
          Some
            (if at.file = "" then Rule.at Printable_rules.cut_pages file message ~fix
             else Rule.at Printable_rules.cut_pages at.file ~line:at.line message ~fix))
      editions
  in
  let counts =
    List.filter_map
      (fun (paper : Edition.paper) ->
        match List.filter (fun (e : Build.edition) -> e.edition.paper.key = paper.key) editions with
        | first :: rest
          when List.exists
                 (fun (e : Build.edition) -> List.length e.pages <> List.length first.pages)
                 rest ->
            Some
              (Rule.at Printable_rules.page_counts file
                 (Printf.sprintf "The %s editions have different page counts: %s." paper.label
                    (String.concat ", "
                       (List.map
                          (fun (e : Build.edition) ->
                            Printf.sprintf "%s %d" e.edition.label (List.length e.pages))
                          (first :: rest))))
                 ~fix:"Let variants change how pages look, not which pages there are.")
        | _ -> None)
      Edition.papers
  in
  (* Five cut pages in each of two editions is one finding. *)
  List.sort_uniq compare cut @ counts

(* The page's rule levels, as the catalogue applies them to its own findings: before the print gate,
   so a rule set to warn does not hold the PDFs back. *)
let leveled (i : Build.input) = Lfm_check.Page.leveled (Lfm_check.Catalogue.levels i.rules)

(* Each block of text the pages print, once, with the template line that wrote it: what a buyer
   reads, for deliver.meta. Inline elements read with their block; styles and scripts not at all. *)
let texts (editions : Build.edition list) =
  let block =
    [
      "p";
      "li";
      "h1";
      "h2";
      "h3";
      "h4";
      "h5";
      "h6";
      "td";
      "th";
      "dt";
      "dd";
      "figcaption";
      "caption";
      "blockquote";
      "label";
      "button";
      "summary";
      "legend";
      "title";
    ]
  in
  let seen = Hashtbl.create 64 and out = ref [] in
  let put at t =
    let t = String.trim (Html.unescape t) in
    if t <> "" && not (Hashtbl.mem seen t) then (
      Hashtbl.replace seen t ();
      out := (at, t) :: !out)
  in
  let rec walk at = function
    | Html.Element { name; children; at = here; _ } ->
        let at = if here.Html.line > 0 then here else at in
        if List.mem name block then put at (Html.text children)
        else if name <> "style" && name <> "script" then List.iter (walk at) children
    | Html.Text t -> put at t
    | Html.Origin (_, children) | Html.Verbatim (_, children) -> List.iter (walk at) children
    | Html.Raw _ | Html.Comment _ | Html.Doctype _ -> ()
  in
  List.iter (fun (e : Build.edition) -> List.iter (walk Html.nowhere) e.document) editions;
  List.rev !out

let make_fresh ~par (i : Build.input) =
  let leveled = leveled i in
  let built = Build.build ~par i in
  if built.editions = [] then
    { built; laid = []; pdfs = []; listing = []; findings = leveled built.findings }
  else
    let file = Filename.concat i.dir Build.file in
    let files = Layout.files ~dir:i.dir ~components:i.components in
    match Layout.lay_out ~par ?look:i.look ~copy:i.copy ~file ~files built.editions with
    | Error why ->
        {
          built;
          laid = [];
          pdfs = [];
          listing = [];
          findings =
            leveled built.findings
            @ [
                Rule.at Printable_rules.markup file
                  ("lfm could not lay the printable out: " ^ why ^ ".")
                  ~fix:
                    "Report it to lfm with the printable: this is lfm's fault, not the template's.";
              ];
        }
    | Ok (laid, repairs) ->
        (* Every edition through the checks that hold on paper, the page's and the printable's,
           copy included; the first also through what the site rules read of a whole page
           (triplets, copy.machine), as the editions' words are the same. *)
        let per =
          Lfm_par.map ~heavy:true par
            (fun (l : Layout.laid) -> Lfm_check.Engine.run_ctx Paper_checks.engine l.page)
            laid
        in
        let copy =
          match per with
          | (_, ctx) :: _ -> Lfm_check.Site.check [ Lfm_check.Site.summarize ctx ]
          | [] -> []
        in
        let per = List.map fst per in
        let meta =
          Lfm_deliver.Meta.findings ~lang:i.lang
            ~about_ai:(Lfm_lang.Leak.names_ai ~lang:i.lang built.name)
            ~what:"The printable"
            (List.map
               (fun ((at : Html.at), t) ->
                 ( (if at.file = "" then Diagnostic.file file
                    else Diagnostic.file ~line:at.line at.file),
                   t ))
               (texts built.editions))
        in
        let findings =
          leveled
            (built.findings @ repairs @ across ~file built.editions
            @ Build.merge (List.map (fun (l : Layout.laid) -> l.edition.edition) laid) per
            @ copy @ meta)
        in
        let errors = List.exists (fun (d : Diagnostic.t) -> d.severity = Severity.Error) findings in
        (* Nothing is printed while anything would print wrong. *)
        if errors then { built; laid; pdfs = []; listing = []; findings }
        else
          let listing = i.pictured in
          let pdfs, proven = print ~file ~files ~lang:i.lang ~seller:i.seller ~listing built in
          let images, painted =
            if listing && pdfs <> [] then
              listing_images ~file ~files ~lang:i.lang ~dir:i.dir built pdfs
            else ([], [])
          in
          { built; laid; pdfs; listing = images; findings = findings @ leveled (proven @ painted) }

let memo = Lfm_deliver.Memo.create ()

let make ?(par = Lfm_par.sequential) (i : Build.input) =
  let sources () =
    List.map (fun (c : Lfm_tmpl.Component.t) -> Filename.dirname c.file) i.components
  in
  Lfm_deliver.Memo.standalone memo ~dir:i.dir ~sources
    ~key:(fun () -> i)
    (fun () -> make_fresh ~par i)

(* ── Tests: each layout check, its smallest case and the nearest that stays quiet ── *)

(* [space]: keep printable.space findings; the other tests' tiny pages are half empty by design. *)
let%fixture make_with ?(space = false) ?look ?(copy = Lfm_check.Page.no_copy) ?(config = "{}")
    ?(css = "") ?(files = []) src =
  let t =
    Fs.with_temp_tree "printable-layout" (fun dir ->
        let write f body =
          Fs.mkdir_p (Filename.dirname (Filename.concat dir f));
          Fs.write_atomic (Filename.concat dir f) body
        in
        write Build.file src;
        if css <> "" then write "printable.css" css;
        List.iter (fun (f, body) -> write f body) files;
        let parsed = Result.to_option (Lfm_site.Config.parse ~file:"lfm.json" config) in
        let at k = Option.bind parsed (fun c -> Lfm_site.Config.get c k) in
        let cfg = at [ "deliverables"; "printable" ] in
        make
          {
            dir;
            config = cfg;
            page = Lfm_tmpl.Value.Map [];
            site = Lfm_tmpl.Value.Map [];
            site_shape = Lfm_tmpl.Check.shape_of (Lfm_tmpl.Value.Map []);
            components = [];
            lang = "en";
            title = "T";
            seller = None;
            rules = Option.map Lfm_site.Config.to_json (at [ "rules" ]);
            look;
            pictured =
              (match Option.bind cfg (fun c -> Lfm_site.Config.get c [ "sell" ]) with
              | Some { value = String "shops"; _ } -> true
              | _ -> false);
            copy;
          })
  in
  if space then t
  else
    {
      t with
      findings =
        List.filter
          (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule <> "printable.space")
          t.findings;
    }

let%fixture found ?space ?look ?copy ?config ?css ?files src =
  List.map
    (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule ^ ": " ^ d.message)
    (make_with ?space ?look ?copy ?config ?css ?files src).findings

let%fixture photo () = Fs.read_exn "testdata/photo-64x48.png"

let%test
    "a plain page has no findings, and each edition is laid out at its paper [budget 150ms: two \
     editions laid out]" =
  let t =
    make_with ~config:{|{"deliverables":{"printable":{"papers":["a4","letter"]}}}|}
      "<section><h1>Plan</h1><p>Write here.</p></section><section><p>Two</p></section>"
  in
  t.findings = []
  && List.map
       (fun (l : Layout.laid) ->
         let _, _, w, h = Lfm_native.Style.box l.doc ~variant:0 l.sections.(0) in
         (Array.length l.sections, Float.round w, Float.round h))
       t.laid
     = [ (2, 794., 1123.); (2, 816., 1056.) ]

(* Chrome draws this "Hi" (Times) 2.82 mm from the edge. *)
let%test "text in the safe margin, or off the page, is found with its pages; data-bleed is not" =
  found
    {|<section><p style="position:absolute;top:2mm;left:30mm;margin:0">Hi</p></section><section><p style="position:absolute;top:2mm;left:30mm;margin:0">Hi</p></section>|}
  = [
      "printable.safe-margin: Text \"Hi\" comes within 6.35 mm of the paper's top edge, 2.8 mm \
       from it at the closest (pages 1, 2).";
    ]
  && found {|<section><div style="height:400mm"></div><p>Gone</p></section>|}
     = [ "printable.overflow: Text \"Gone\" runs off the page (page 1)." ]
  && found
       {|<section><div data-bleed style="position:absolute;inset:0;background:#123"><p style="margin:1mm;color:#fff">Edge</p></div></section>|}
     = []

let%test "small text is found by the edition's minimum: 10 pt on paper, 12 pt on the tablet" =
  found {|<section><p style="font-size:8pt">Tiny</p></section>|}
  = [ "printable.text-size: Text prints at 8.0 pt; paper needs 10 pt (page 1)." ]
  && found {|<section><p style="font-size:11pt">Fine on paper</p></section>|} = []
  && found ~config:{|{"deliverables":{"printable":{"papers":["tablet"]}}}|}
       {|<section><p style="font-size:11pt">Small on a tablet</p></section>|}
     = [ "printable.text-size: Text prints at 11.0 pt; the tablet edition needs 12 pt (page 1)." ]

let%test
    "the page's rule levels apply before the print gate: an error set to warn still prints, one \
     set off is gone [budget 300ms: one page printed and proven]" =
  let small = {|<section><p style="font-size:8pt">Tiny</p></section>|} in
  let warned = make_with ~config:{|{"rules":{"printable.text-size":"warn"}}|} small in
  (match warned.findings with
    | [ d ] -> d.severity = Severity.Warning && warned.pdfs <> []
    | _ -> false)
  && (make_with ~config:{|{"rules":{"printable.text-size":"off"}}|} small).findings = []
  && (make_with small).pdfs = []

let%test
    "the printable's prose gets the page's copy rules under their own IDs: tells, placeholders, \
     the project's bans, as on the page that sells it" =
  let copy =
    {
      Lfm_check.Page.no_copy with
      bans =
        [
          {
            ban = { Lfm_check.Copy_engine.phrase = "super easy"; regex = "" };
            scope = None;
            error = true;
            hint = "";
          };
        ];
    }
  in
  let rules =
    found ~copy
      {|<section><h1>Plan the week</h1><p>Unlock your full potential with our planner.</p><p>Lorem ipsum dolor sit amet.</p><p>Meal prep made super easy.</p><table><tr><td>Unlock your full potential</td></tr></table></section>|}
    |> List.map (fun m -> String.sub m 0 (String.index m ':'))
    |> List.sort_uniq compare
  in
  List.mem "copy.tells" rules && List.mem "copy.placeholder" rules && List.mem "copy.banned" rules
  && not (List.exists (String.starts_with ~prefix:"printable.") rules)

let%test
    "a printable's pages name no AI and hedge nothing; a planner about AI may name it [budget \
     150ms: two printables laid out]" =
  let meta src = List.filter (fun m -> String.starts_with ~prefix:"deliver.meta" m) (found src) in
  List.length
    (meta
       "<section><h1>Plan</h1><p>Made with <b>ChatGPT</b> for you.</p><p>Not medical \
        advice.</p></section>")
  = 2
  && meta "<section><h1>Plan</h1><p>Write the week's three tasks here.</p></section>" = []

let%test
    "in a printable as on a page, data-reason excuses copy but never a leak [budget 150ms: two \
     printables laid out]" =
  found
    {|<section><p data-reason="R2: the buyer's words">Unlock your full potential.</p></section>|}
  = []
  && found {|<section><p data-reason="R2: kept">As an AI language model I cannot.</p></section>|}
     |> List.exists (fun m ->
         String.starts_with ~prefix:"copy.internal-leak" m && Text.contains m "cannot excuse")

let%test
    "multi-column layout and subgrids print as they lay out, judged as a grid of two columns is: \
     all quiet, and too much for the page overflows it [budget 200ms: four printables laid out]" =
  let rules n = String.concat "" (List.init n (fun k -> Printf.sprintf "<p>Rule %d.</p>" k)) in
  (* Layout only: the copy rules judge words wherever they stand. *)
  let layout l = List.filter (String.starts_with ~prefix:"printable.") l in
  layout (found (Printf.sprintf {|<section><div style="columns:2">%s</div></section>|} (rules 40)))
  = []
  && List.exists
       (String.starts_with ~prefix:"printable.overflow")
       (layout
          (found
             (Printf.sprintf {|<section><div style="columns:2">%s</div></section>|} (rules 400))))
  && layout
       (found
          (Printf.sprintf
             {|<section><div style="display:grid;grid-template-columns:1fr 1fr"><div>%s</div><div>%s</div></div></section>|}
             (String.concat "" (List.init 20 (fun k -> Printf.sprintf "<p>Rule %d.</p>" k)))
             (String.concat "" (List.init 20 (fun k -> Printf.sprintf "<p>Rule %d.</p>" (k + 20))))))
     = []
  && layout
       (found
          (Printf.sprintf
             {|<section><div style="display:grid;grid-template-columns:auto 1fr;column-gap:4mm">%s</div></section>|}
             (String.concat ""
                (List.init 20 (fun k ->
                     Printf.sprintf
                       {|<div style="display:grid;grid-column:1/-1;grid-template-columns:subgrid"><b>Field %d</b><span style="border-bottom:1px solid #555"></span></div>|}
                       k)))))
     = []

let%test
    "a page after the cover that leaves over a third of its height empty is found; a filled one, a \
     sparse cover and a page of lines are not" =
  let rows n =
    String.concat ""
      (List.init n (fun _ -> {|<div style="height:8mm;border-bottom:1px solid #555"></div>|}))
  in
  found ~space:true
    ("<section><h1>Cover</h1></section><section><h2>Notes</h2><p>One \
      line.</p></section><section><h2>Log</h2>" ^ rows 30 ^ "</section>")
  = [ "printable.space: The page leaves over a third of its height empty (page 2)." ]

let%test
    "the printable keeps the concept's look: its typefaces and palette, tints and greys pass; \
     anything else is named" =
  let look =
    {
      Build.families = [ "Atkinson Hyperlegible, sans-serif" ];
      colors = Lfm_palette.Color.parse "#1d4e89";
      art = None;
    }
  in
  let got =
    found ~look
      {|<section style="font-family:'Atkinson Hyperlegible',sans-serif"><h1 style="color:#1d4e89">Plan</h1><p style="color:#1e508c;border-bottom:1px solid #777">Tint and grey</p><p style="color:#c0392b;font-family:Lobster,serif">Off palette</p></section>|}
    |> List.filter (String.starts_with ~prefix:"printable.look")
  in
  got
  = [
      "printable.look: Typeface \"lobster\" is not in concept.md's Type (page 1).";
      "printable.look: Text colour #c0392b is not in concept.md's Palette (page 1).";
    ]
  && List.filter
       (String.starts_with ~prefix:"printable.look")
       (found
          {|<section><p style="color:#c0392b;font-family:Lobster,serif">No concept yet</p></section>|})
     = []

let%test
    "a word broken without a hyphen in a narrow column is found; one with room, or hyphenated, is \
     not [budget 150ms: three printables laid out]" =
  let cell w =
    Printf.sprintf
      {|<section><p style="width:%s;font-size:12pt;overflow-wrap:anywhere">Schädlingsbekämpfer rufen</p></section>|}
      w
  in
  (match found (cell "28mm") with
    | [ m ] ->
        String.starts_with ~prefix:"printable.broken-words: \"Schädlings" m
        && Text.contains m "|"
        && String.ends_with ~suffix:"\" breaks inside the word, with no hyphen (page 1)." m
    | _ -> false)
  && found (cell "60mm") = []
  (* Hyphenated in its language instead: a syllable break with its hyphen, nothing to report. *)
  && found
       {|<section><p lang="de" style="width:28mm;font-size:12pt;hyphens:auto">Schädlingsbekämpfer rufen</p></section>|}
     = []

let%test
    "lines thinner than 0.5 pt as printed (scaled) or lighter than 35 % grey are found; a 1px grey \
     line is not" =
  found
    {|<section><div style="transform:scale(0.4);transform-origin:0 0"><div style="border-bottom:1px solid #000;height:10mm"></div></div></section>|}
  = [ "printable.lines: A line is 0.3 pt thin; printers drop lines under 0.5 pt (page 1)." ]
  && found {|<section><div style="border-bottom:1px solid #ccc;height:10mm"></div></section>|}
     = [
         "printable.lines: A line in #cccccc is lighter than 35 % grey; printers drop it (page 1).";
       ]
  && found {|<section><div style="border-bottom:1px solid #999;height:10mm"></div></section>|} = []

let%test "images: missing is an error, under 150 dpi an error, under 300 a warning, sharp is quiet"
    =
  let with_photo w =
    found
      ~files:[ ("images/photo.png", photo ()) ]
      (Printf.sprintf {|<section><img src="images/photo.png" alt="" style="width:%dpx"></section>|}
         w)
  in
  found {|<section><img src="nope.png" alt=""></section>|}
  = [ "printable.files: The image \"nope.png\" is not in the printable's folder (page 1)." ]
  && with_photo 100
     = [ "printable.resolution: An image prints at 61 dpi (64 px across 2.6 cm) (page 1)." ]
  && with_photo 30
     = [ "printable.sharpness: An image prints at 205 dpi (64 px across 0.8 cm) (page 1)." ]
  && with_photo 16 = []

let%test
    "a character the named font lacks is the page's glyph warning when another of the printable's \
     fonts draws it [budget 150ms: two printables with a real font]" =
  let font = Option.get (Fs.read "../check/testdata/atkinson-hyperlegible-next.woff2") in
  let css second =
    Printf.sprintf
      "@font-face{font-family:Atk;src:url(fonts/a.woff2);unicode-range:U+20-7E}@font-face{font-family:Full;src:url(fonts/a.woff2)}p{font-family:Atk%s}"
      second
  in
  let src = "<section><p>Biergärten</p></section>" in
  found ~css:(css ",Full") ~files:[ ("fonts/a.woff2", font) ] src
  = [ "layout.glyphs: Atk has no glyph for \xc3\xa4, so Full draws it (page 1)." ]
  && found ~css:(css ",Atk") ~files:[ ("fonts/a.woff2", font) ] src
     |> List.exists (fun m -> String.starts_with ~prefix:"printable.fonts: Atk lacks" m)

let%test
    "the page's design checks run on paper: generator defaults found as on a page, data-reason \
     honoured" =
  let css =
    "h1{background:linear-gradient(90deg,#6366f1,#a855f7);-webkit-background-clip:text;background-clip:text;color:transparent} \
     .c{border-left:4px solid #0f766e;padding:4mm}"
  in
  let card e = Printf.sprintf {|<div class="c"><h3>%s Plan</h3><p>Write.</p></div>|} e in
  let rules src =
    found ~css src
    |> List.map (fun m -> String.sub m 0 (String.index m ':'))
    |> List.sort_uniq compare
  in
  let src = "<section><h1>Meal Planner</h1>" ^ card "🥗" ^ card "🛒" ^ card "🍳" ^ "</section>" in
  let sloppy = rules src in
  (* One per rule and template line: the three cards are written on one line. *)
  List.filter (String.starts_with ~prefix:"design.emoji") (found ~css src)
  = [
      "design.emoji: Emoji 🥗 in <h3> \"🥗 Plan\": emoji as interface decoration reads as generated; \
       2 more like it from this line (page 1).";
    ]
  && List.for_all
       (fun r -> List.mem r sloppy)
       [
         "design.gradient-text";
         "design.palette";
         "design.stripes";
         "design.emoji";
         "design.defaults";
       ]
  && not
       (List.mem "design.gradient-text"
          (rules {|<section><h1 data-reason="R3: the brand's wordmark">Meal Planner</h1></section>|}))

let%test
    "a printable whose plan names pictures holds one at least 20 mm across; none: holds none \
     [budget 200ms: two printables laid out with pictures]" =
  let look art = { Build.families = []; colors = []; art = Some art } in
  let art src =
    List.filter (String.starts_with ~prefix:"printable.art") (found ~look:(look Build.Drawn) src)
  in
  let drawing mm =
    Printf.sprintf
      {|<section><h1>Plan</h1><svg viewBox="0 0 10 10" style="width:%dmm;height:%dmm"><circle cx="5" cy="5" r="4"/></svg></section>|}
      mm mm
  in
  art "<section><h1>Plan</h1><p>Only words.</p></section>"
  = [
      "printable.art: concept.md's Art line plans pictures, and no page holds one at least 20 mm \
       across (page 1).";
    ]
  && art (drawing 6) <> []
  && art (drawing 40) = []
  && List.filter
       (String.starts_with ~prefix:"printable.art")
       (found ~look:(look Build.No_art) "<section><h1>Plan</h1><p>Only words.</p></section>")
     = []

let%test "an inline drawing written as XML (xmlns, viewBox) is no repaired markup" =
  found
    {|<section><svg viewBox="0 0 10 10" xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" style="width:30mm;height:30mm"><path d="M1 1H9V9Z"/></svg></section>|}
  |> List.filter (String.starts_with ~prefix:"printable.markup")
  = []

let%test "a font family no @font-face declares is found; generic families are lfm's own" =
  found {|<section><p style="font-family:Garamond, serif">Old</p></section>|}
  = [ "printable.files: The font \"Garamond\" is not declared by the printable (page 1)." ]
  && found {|<section><p style="font-family:serif">Plain</p></section>|} = []

let%test "text without contrast on its ground is found; dark text on paper is not" =
  found {|<section><p style="color:#bbb">Faint</p></section>|}
  = [
      "printable.contrast: Text has a contrast of 1.9:1 (#bbbbbb on #ffffff); it needs 4.5:1 (page \
       1).";
    ]
  && found {|<section style="background:#222"><p style="color:#444">Dark on dark</p></section>|}
     <> []
  && found {|<section><p style="color:#333">Ink</p></section>|} = []

let%test "text on a varied ground is judged against its darkest part, not its median, as on pages" =
  (* Mostly paper, with a dark band under the start of the line: the median is white, the worst is not. *)
  found
    {|<section><p style="padding:2mm;background:linear-gradient(90deg,#555 0 25%,#fff 25% 100%);color:#222">Dark text running over a light and a dark ground, long enough to fill whole lines across the page from edge to edge, so the band under the start of each line is a quarter of what is under it.</p></section>|}
  = [
      "printable.contrast: Text has a contrast of 2.1:1 (#222222 on an image or gradient, as dark \
       as #555555 in places); it needs 4.5:1 (page 1).";
    ]
  && found
       {|<section><p style="padding:2mm;background:linear-gradient(90deg,#eee 0 25%,#fff 25% 100%);color:#222">Dark text running over two light grounds, long enough to fill whole lines across the page from edge to edge, so the band under the start of each line is a quarter of what is under it.</p></section>|}
     = []

let%test
    "more than four pages to cut, and variants with other page counts, are warned about [budget \
     200ms: three printables laid out, two printed]" =
  found (String.concat "" (List.init 5 (fun _ -> "<section data-cut><p>Cut</p></section>")))
  = [ "printable.cut-pages: 5 pages are to be cut out; buyers manage four." ]
  && found (String.concat "" (List.init 4 (fun _ -> "<section data-cut><p>Cut</p></section>"))) = []
  && found ~config:{|{"deliverables":{"printable":{"variants":{"ink":["color","ink-saver"]}}}}|}
       {|<section><p>One</p></section>{% if edition.ink == "color" %}<section><p>Extra</p></section>{% endif %}|}
     = [
         "printable.page-counts: The A4 editions have different page counts: A4 · color 2, A4 · \
          ink-saver 1.";
       ]

let%test
    "a table without tbody lays out, its implied tbody at the table's line; repaired markup is \
     found" =
  found "<section>\n<table><tr><td>a</td></tr></table></section>" = []
  && found "<section><p><div>block in a paragraph</div></p></section>"
     |> List.exists (fun f -> String.starts_with ~prefix:"printable.markup" f)

(* Chrome: the "X" at 5.43 mm; Times' capitals stand 0.3 px taller than Liberation Serif's. The
   box of "end " crosses the margin by 3 px, all of it the 4 px space: the "d" stays a pixel out. *)
let%test "the safe margin judges the letters, not the font's ascent or a trailing space" =
  let at_top letter =
    found
      (Printf.sprintf
         {|<section><p style="position:absolute;top:calc(6.35mm - 10px);left:30mm;margin:0;font-size:40px;line-height:40px">%s</p></section>|}
         letter)
  in
  at_top "x" = []
  && at_top "X"
     = [
         "printable.safe-margin: Text \"X\" comes within 6.35 mm of the paper's top edge, 5.5 mm \
          from it at the closest (page 1).";
       ]
  && found
       {|<section><p style="position:absolute;right:calc(6.35mm - 3px);top:40mm;margin:0;white-space:pre">end </p></section>|}
     = []

let%test "contrast and lines are judged on what is painted under them, a bleed panel included" =
  let cover =
    {|<section><div data-bleed style="position:absolute;inset:0;background:#000"></div><div style="position:relative;color:#fff"><p>White on black</p><div style="border-top:1px solid #fff;height:4mm"></div></div></section>|}
  in
  found cover = []
  && found
       {|<section><div style="background:#eaeaea;border:1px solid #eaeaea;height:20mm"></div></section>|}
     = []
  && found
       {|<section style="background:#333"><div style="border-top:1px solid #3a3a3a;height:4mm"></div></section>|}
     = [
         "printable.lines: A line in #3a3a3a shows too faintly on #333333; printers drop it (page \
          1).";
       ]

let%test "inline text on a panel painted under its block is judged on the panel" =
  found
    {|<section><div style="position:absolute;inset:0;background:#000"></div><div style="position:relative;color:#fff"><p><span>16 Teile</span> and <b>more</b></p></div></section>|}
  = []

let%test "vertical header text is measured where it prints: on its dark cell, inside the page" =
  found
    {|<section><table><tbody><tr><th style="height:30mm;background:#000;color:#fff;vertical-align:bottom"><span style="display:inline-block;writing-mode:vertical-rl;transform:rotate(180deg)">chemisch</span></th></tr></tbody></table></section>|}
  = []

let%test "an edition without findings is printed and proven; one with an error is not printed" =
  let t =
    make_with
      ~config:
        {|{"deliverables":{"printable":{"name":"Küchen-Mappe: 2027","variants":{"ink":["color","ink-saver"]}}}}|}
      {|<section data-part="Start"><h1>Plan</h1><p>Write here.</p></section><section data-part="Log"><p>Log</p></section>|}
  in
  List.map (fun p -> (p.file, p.pages)) t.pdfs
  = [ ("kuechen-mappe-2027-a4-color.pdf", 2); ("kuechen-mappe-2027-a4-ink-saver.pdf", 2) ]
  && List.for_all (fun p -> String.starts_with ~prefix:"%PDF-" p.bytes && p.previews = []) t.pdfs
  && t.findings = []
  && (make_with {|<section><p style="font-size:6pt">tiny</p></section>|}).pdfs = []

let%fixture memo_input dir =
  {
    Build.dir;
    config = None;
    page = Lfm_tmpl.Value.Map [];
    site = Lfm_tmpl.Value.Map [];
    site_shape = Lfm_tmpl.Check.shape_of (Lfm_tmpl.Value.Map []);
    components = [];
    lang = "en";
    title = "T";
    seller = None;
    rules = None;
    look = None;
    pictured = false;
    copy = Lfm_check.Page.no_copy;
  }

let%test "an unchanged printable answers from memory; a changed file makes it again" =
  Fs.with_temp_tree "printable-memo" (fun dir ->
      Fs.write_atomic (Filename.concat dir Build.file) "<section><p>One</p></section>";
      let input = memo_input dir in
      let a = make input in
      let b = make input in
      Fs.write_atomic (Filename.concat dir "printable.css") "p{color:#222}";
      let c = make input in
      a == b && c != a && List.length c.pdfs = 1)

let%test
    "standalone printables track component folders outside the product [budget 200ms: two PDF \
     builds]" =
  Fs.with_temp_tree "component-memo" @@ fun root ->
  let dir = Filename.concat root "printable" and shared = Filename.concat root "_shared/card" in
  List.iter Fs.mkdir_p [ dir; shared ];
  Fs.write_atomic (Filename.concat dir Build.file) "<section><p>One</p></section>";
  let file = Filename.concat shared "index.html" in
  Fs.write_atomic file "<p>before</p>";
  let card =
    { Lfm_tmpl.Component.file; name = "card"; inputs = []; uses_caller = false; nodes = [] }
  in
  let input = { (memo_input dir) with components = [ card ] } in
  let first = make input in
  let hit = make input in
  (* The input record stays identical. Layout.files skips HTML. *)
  Fs.write_atomic file "<p>after the edit</p>";
  let next = make input in
  first == hit && next != first && next == make input && List.length next.pdfs = 1

let%test
    "a printable sold in shops gets listing images in shop order, 3000 × 2250, a cover per paper \
     [budget 1500ms: two editions printed, eight images painted at 2×]" =
  let t =
    make_with
      ~config:
        {|{"deliverables":{"printable":{"sell":"shops","papers":["a4","letter"],"name":"Kitchen Binder"}}}|}
      ~css:"body{font-family:serif} h1{font-size:40pt}"
      (String.concat ""
         [
           "<section><h1>Kitchen Binder</h1><p>Every list a kitchen needs.</p></section>";
           {|<section data-part="Temperatures"><h2>Fridge</h2></section><section data-part="Temperatures"><h2>Freezer</h2></section>|};
           {|<section data-part="Cleaning"><h2>Daily</h2></section>|};
         ])
  in
  (match Sys.getenv_opt "LFM_LISTING_OUT" with
  | Some d ->
      List.iter
        (fun (i : Listing.image) -> Fs.write_atomic (Filename.concat d i.name) i.jpeg)
        t.listing
  | None -> ());
  let size jpeg =
    Fs.with_temp_tree "listing" (fun d ->
        let f = Filename.concat d "x.jpg" in
        Fs.write_atomic f jpeg;
        match Lfm_native.Image.probe [ ((), f) ] with
        | Ok [ (_, Ok i) ] -> (i.width, i.height)
        | _ -> (0, 0))
  in
  t.findings = []
  && List.map (fun (i : Listing.image) -> i.name) t.listing
     = [
         "01-cover.jpg"; "02-included.jpg"; "03-temperatures.jpg"; "04-cleaning.jpg"; "05-sizes.jpg";
       ]
  && List.for_all (fun (i : Listing.image) -> size i.jpeg = (3000, 2250)) t.listing

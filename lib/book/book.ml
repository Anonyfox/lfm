open Lfm_base

(* Readers skip front matter longer than this; a disclaimer that long reads as fear. *)
let max_front_note = 150
let folder = "deliverables/book"

type state = {
  dir : string;
  plan : Plan.t option;
  findings : Diagnostic.t list;
  next : Plan.row option;
  written : int;
  complete : bool;
  measures : (int * Lfm_lang.Reader.measure list) list;
  files : (string * string) list;
}

let read dir f = Fs.read (Filename.concat dir f)

(* The plan, its findings and the written chapters' texts. *)
let load ?known ~dir ~shown () =
  match read dir Plan.file with
  | None -> None
  | Some concept ->
      let plan, findings = Plan.parse ?known ~file:(shown ^ "/" ^ Plan.file) concept in
      let chapters = List.filter (fun (r : Plan.row) -> r.status <> Plan.Planned) plan.chapters in
      let missing, texts =
        List.partition_map
          (fun (r : Plan.row) ->
            match read dir r.file with
            | Some source -> Right { Chapters.row = r; path = shown ^ "/" ^ r.file; source }
            | None ->
                Left
                  (Rule.at Book_rules.chapter
                     (shown ^ "/" ^ Plan.file)
                     ~line:r.line
                     (Printf.sprintf "Chapter %d is marked written, but %s does not exist." r.n
                        r.file)
                     ~fix:"Write the chapter, or set its Status back to planned."))
          chapters
      in
      let ledger, ledger_findings =
        match read dir Ledger.file with
        | Some t -> Ledger.parse ~file:(shown ^ "/" ^ Ledger.file) t
        | None -> (Ledger.empty, [])
      in
      Some (concept, plan, findings @ missing @ ledger_findings, texts, ledger)

(* A file name from a title. *)
let slug title = Slug.make ~fallback:"book" title

(* The newest source file's time, as dcterms:modified: the same files give the same book. *)
let modified dir files =
  let t =
    List.fold_left
      (fun acc f ->
        try max acc (Fs.stat (Filename.concat dir f)).st_mtime with Unix.Unix_error _ -> acc)
      0. files
  in
  let tm = Unix.gmtime t in
  Printf.sprintf "%04d-%02d-%02dT%02d:%02d:%02dZ" (tm.tm_year + 1900) (tm.tm_mon + 1) tm.tm_mday
    tm.tm_hour tm.tm_min tm.tm_sec

let images dir =
  let d = Filename.concat dir "images" in
  Fs.entries d
  |> List.filter_map (fun n ->
      if n.[0] = '.' then None else Option.map (fun b -> (n, b)) (Fs.read (Filename.concat d n)))

(* The EPUB's fonts, as the print sets the book: the faces of Lora its text uses, unless book.css
   brings fonts of its own (an @font-face), and every file book.css loads from the book's folder.
   Lora goes in whole, as TrueType, with its licence beside it: the OFL lets a font travel unchanged
   with a book, while a subset would be a modified font that may not keep the reserved name. *)
let epub_fonts ~dir ~css (parts : Epub.part list) =
  let loaded =
    List.filter_map
      (fun u ->
        if List.mem ".." (String.split_on_char '/' u) || String.starts_with ~prefix:"/" u then None
        else Option.map (fun b -> (u, b)) (Fs.read (Filename.concat dir u)))
      (Epub.css_urls css)
  in
  if Text.contains css "@font-face" then ("", loaded)
  else
    let text = String.concat "\n" (List.map (fun (p : Epub.part) -> p.title ^ p.body) parts) in
    (* The faces the text sets, read in one pass over its tags. Italic: em, i, blockquote or cite.
       Bold italic: em inside strong or a heading, or strong inside em, where inside means the
       element's latest opening comes after its latest closing. *)
    let italic = ref false and bold_italic = ref false in
    let strong = ref false and em = ref false and heading = Array.make 7 false in
    let level i = match text.[i] with '1' .. '6' as c -> Char.code c - 48 | _ -> 0 in
    let n = String.length text in
    let rec go i =
      match String.index_from_opt text i '<' with
      | None -> ()
      | Some i ->
          let at = Text.at text i in
          if at "</strong>" then strong := false
          else if at "</em>" then em := false
          else if at "</h" && i + 4 < n && level (i + 3) > 0 && text.[i + 4] = '>' then
            heading.(level (i + 3)) <- false
          else if at "<strong" then (
            if !em then bold_italic := true;
            strong := true)
          else if at "<em" then (
            italic := true;
            if !strong || Array.exists Fun.id heading then bold_italic := true;
            em := true)
          else if at "<h" && i + 2 < n && level (i + 2) > 0 then heading.(level (i + 2)) <- true
          else if at "<i>" || at "<blockquote" || at "<cite" then italic := true;
          if not !bold_italic then go (i + 1)
    in
    go 0;
    let italic = !italic and bold_italic = !bold_italic in
    let faces =
      List.filter_map
        (fun (key, weight, style, used) ->
          match (used, List.assoc_opt key Fonts_data.files) with
          | true, Some b -> Some (key, weight, style, b)
          | _ -> None)
        [
          ("Lora-Regular", 400, "normal", true);
          ("Lora-Bold", 700, "normal", true);
          ("Lora-Italic", 400, "italic", italic);
          ("Lora-BoldItalic", 700, "italic", bold_italic);
        ]
    in
    ( String.concat ""
        (List.map
           (fun (key, weight, style, _) ->
             Printf.sprintf
               "@font-face{font-family:\"Lora\";font-weight:%d;font-style:%s;src:url(fonts/%s.ttf)}\n"
               weight style key)
           faces)
      ^ "body{font-family:\"Lora\",serif}\n",
      List.map (fun (key, _, _, b) -> ("fonts/" ^ key ^ ".ttf", b)) faces
      @ (match List.assoc_opt "OFL" Fonts_data.files with
        | Some licence when faces <> [] -> [ ("fonts/OFL.txt", licence) ]
        | _ -> [])
      @ loaded )

let build ~lang ~author ~publisher ~description ~imprint ~matter ~dir ~shown (plan : Plan.t)
    (texts : Chapters.text list) (chapters : Pages.part list) complete =
  let side front =
    List.filter_map
      (fun ((m : Plan.matter), (r : Lfm_lang.Markdown.Book.t)) ->
        if m.front = front then
          Some { Epub.title = m.part; body = r.body; kind = (if front then `Front else `Back) }
        else None)
      matter
  in
  let parts =
    side true
    @ List.map
        (fun (c : Pages.part) -> { Epub.title = c.title; body = c.body; kind = `Chapter c.n })
        chapters
    @ side false
  in
  let imgs = images dir in
  let cover =
    List.find_map
      (fun (n, _) -> if Filename.remove_extension n = "cover" then Some n else None)
      imgs
  in
  let css = Option.value (Fs.read (Filename.concat dir "book.css")) ~default:"" in
  let fonts, assets = epub_fonts ~dir ~css parts in
  let input =
    {
      Epub.lang;
      title = plan.title;
      subtitle = plan.subtitle;
      author;
      publisher;
      isbn = None;
      description;
      modified = modified dir (Plan.file :: List.map (fun (t : Chapters.text) -> t.row.file) texts);
      parts;
      images = imgs;
      cover;
      css = fonts ^ css;
      assets;
      imprint;
    }
  in
  match Epub.write input with
  | Ok bytes -> (Some ((slug plan.title ^ if complete then "" else "-preview") ^ ".epub", bytes), [])
  | Error problems ->
      ( None,
        List.map
          (fun p ->
            Rule.at Book_rules.epub
              (shown ^ "/" ^ Plan.file)
              ~line:1 p
              ~fix:
                (if Epub.ours p then
                   "Report this to lfm with the book: the package is lfm's to write."
                 else "Fix the chapter it names, then compile again."))
          problems )

let check ?par ?known ?copy ?(author = "") ?(publisher = "") ?stores ~lang ~dir ~shown () =
  match load ?known ~dir ~shown () with
  | None ->
      {
        dir;
        plan = None;
        findings = [];
        next = None;
        written = 0;
        complete = false;
        measures = [];
        files = [];
      }
  | Some (concept, plan, findings, texts, ledger) ->
      let lang = Option.value plan.language ~default:lang in
      let r = Chapters.check ?par ~lang ~plan ~concept ~known:(Ledger.names ledger) texts in
      let complete =
        plan.chapters <> []
        && List.for_all (fun (r : Plan.row) -> r.status <> Plan.Planned) plan.chapters
      in
      let ledger_findings =
        Ledger.check
          ~file:(shown ^ "/" ^ Ledger.file)
          ~plan
          ~written:(List.map (fun (t : Chapters.text) -> (t.row, t.source)) texts)
          ~complete ledger
      in
      let sample =
        match plan.sample with
        | Some s when read dir s = None ->
            [
              Rule.at Book_rules.concept
                (shown ^ "/" ^ Plan.file)
                ~line:1
                (Printf.sprintf "The voice sample %s does not exist." s)
                ~fix:
                  "Write three versions of page one and keep the one that fits the Spark as the \
                   sample.";
            ]
        | _ -> []
      in
      let fiction = plan.kind = Plan.Fiction and ai = Meta.about_ai ~lang plan in
      (* The concept's lines that reach the book: title, subtitle and author on the cover and the
         title page, Notice: on the copyright page, where a disclaimer may stand. *)
      let field_findings =
        let only keys =
          String.split_on_char '\n' concept
          |> List.map (fun l ->
              let t = String.trim l in
              match List.find_map (fun k -> Text.drop_prefix ~prefix:(k ^ ":") t) keys with
              | Some v -> v
              | None -> "")
          |> String.concat "\n"
        in
        let at = shown ^ "/" ^ Plan.file in
        Meta.findings ~file:at ~what:"The concept's Book section"
          (Lfm_lang.Leak.scan ~lang ~fiction ~ai ~hedges:true
             (only [ "Title"; "Subtitle"; "Author" ]))
        @ Meta.findings ~file:at ~what:"Notice:"
            (Lfm_lang.Leak.scan ~lang ~fiction ~ai ~hedges:false (only [ "Notice" ]))
        @
        if author = "" then []
        else
          Meta.findings ~file:"lfm.json" ~what:"The author"
            (Lfm_lang.Leak.scan ~lang ~fiction ~ai ~hedges:true author)
      in
      (* Front and back matter: each file exists and starts with its part's heading; a front note
         stays short. *)
      let matter, matter_findings =
        List.fold_right
          (fun (m : Plan.matter) (ok, fs) ->
            let at msg fix =
              Rule.at Book_rules.matter (shown ^ "/" ^ Plan.file) ~line:m.mline msg ~fix
            in
            match read dir m.mfile with
            | None ->
                ( ok,
                  at
                    (Printf.sprintf "%s names %s, which does not exist." m.part m.mfile)
                    "Write the file, or remove the row."
                  :: fs )
            | Some src -> (
                let r = Lfm_lang.Markdown.Book.render ~lang src in
                match Chapters.first_heading src with
                | Some (h, _) when Text.equal_ci h m.part ->
                    let words = Chapters.words src in
                    let long =
                      if m.front && words > max_front_note then
                        [
                          Rule.at Book_rules.matter_length
                            (shown ^ "/" ^ m.mfile)
                            ~line:1
                            (Printf.sprintf "%s runs %d words before chapter one." m.part words)
                            ~fix:
                              "Say it in a few lines; readers skip long notes before chapter one.";
                        ]
                      else []
                    in
                    let talk =
                      Meta.findings
                        ~file:(shown ^ "/" ^ m.mfile)
                        ~what:m.part
                        (Lfm_lang.Leak.scan ~lang ~fiction ~ai ~hedges:true src)
                    in
                    ((m, r) :: ok, long @ talk @ fs)
                | _ ->
                    ( ok,
                      at
                        (Printf.sprintf "%s does not start with # %s." m.mfile m.part)
                        (Printf.sprintf "Start it with # %s." m.part)
                      :: fs )))
          plan.matter ([], [])
      in
      let all =
        findings @ sample @ r.findings @ ledger_findings @ matter_findings @ field_findings
      in
      let errors = List.exists (fun (d : Diagnostic.t) -> d.severity = Severity.Error) all in
      let listing, listing_findings =
        match read dir Lfm_deliver.Shop_listing.file with
        | Some text when complete ->
            let l, ds =
              Lfm_deliver.Shop_listing.check ~lang ?copy ~about_ai:ai ~fiction
                ~file:(shown ^ "/" ^ Lfm_deliver.Shop_listing.file)
                ~offer:None text
            in
            (Some l, ds)
        | Some text ->
            (* While the book is written, only what a buyer must never read. *)
            ( None,
              Lfm_deliver.Shop_listing.leaks ~lang ~about_ai:ai ~fiction
                ~file:(shown ^ "/" ^ Lfm_deliver.Shop_listing.file)
                text )
        | None -> (None, [])
      in
      (* The cover and the paperback's back, once the book goes to stores. *)
      let trim =
        Option.value
          (List.assoc_opt plan.trim Pages.trims)
          ~default:(List.assoc Pages.default_trim Pages.trims)
      in
      let generated = match listing with Some l -> l.ai_text = "generated" | None -> false in
      let paperback =
        List.exists
          (fun (c : Stores.channel) ->
            List.mem `Paperback c.takes
            && (match stores with Some keys -> List.mem c.key keys | None -> true)
            && not (generated && c.refuses_generated <> None))
          Stores.channels
      in
      let cover =
        match listing with
        | Some _ -> Option.map (fun (n, p) -> (n, p, Cover.probe p)) (Cover.find dir)
        | None -> None
      in
      let cover_findings =
        match listing with
        | None -> []
        | Some l ->
            Cover.check ~shown:(shown ^ "/images") ~trim ~paperback
              (Option.map (fun (n, _, r) -> (n, Result.map snd r)) cover)
            @
            if paperback && l.back_cover = "" then
              [
                Rule.at Book_rules.cover
                  (shown ^ "/" ^ Lfm_deliver.Shop_listing.file)
                  ~line:1 "The paperback's back has no text."
                  ~fix:
                    (Printf.sprintf
                       "Add ## Back cover after ## Description in listing.md: what the book \
                        promises, in a few short paragraphs, at most %d characters."
                       Lfm_deliver.Shop_listing.max_back_cover);
              ]
            else []
      in
      let cover_findings =
        match listing with
        | Some _ when (if author <> "" then author else plan.author) = "" ->
            Rule.at Book_rules.author
              (shown ^ "/" ^ Plan.file)
              ~line:1 "The book has no author yet; stores print the name on every listing."
              ~fix:
                "Ask the owner, and write it as Author: in the Book section or                  \
                 deliverables.book.author in lfm.json."
            :: cover_findings
        | _ -> cover_findings
      in
      (* The cover's own text: what buyers see before the book. The listing has its scan above. *)
      let leak_findings =
        match read dir "cover.html" with
        | Some html ->
            (* Styles and scripts are not text: dropped, their line breaks kept. *)
            let low = String.lowercase_ascii html in
            let b = Buffer.create (String.length html) in
            let rec go i =
              let next =
                List.filter_map
                  (fun (o, c) -> Option.map (fun j -> (j, c)) (Text.find ~from:i low o))
                  [ ("<style", "</style>"); ("<script", "</script>") ]
                |> List.sort compare
              in
              match next with
              | [] -> Buffer.add_string b (String.sub html i (String.length html - i))
              | (j, close) :: _ ->
                  Buffer.add_string b (String.sub html i (j - i));
                  let e =
                    match Text.find ~from:j low close with
                    | Some e -> e + String.length close
                    | None -> String.length html
                  in
                  String.iter
                    (fun c -> if c = '\n' then Buffer.add_char b c)
                    (String.sub html j (e - j));
                  go e
            in
            go 0;
            Meta.findings ~file:(shown ^ "/cover.html") ~what:"The cover"
              (Lfm_lang.Leak.scan ~lang ~fiction ~ai ~hedges:true (Buffer.contents b))
        | None -> []
      in
      let blocked =
        List.exists
          (fun (d : Diagnostic.t) -> d.severity = Severity.Error)
          (listing_findings @ cover_findings @ leak_findings)
      in
      (* The store description, else the promise's first line: never the plan's fields. As
         plain text: an EPUB's description is shown as written. *)
      let description =
        match listing with
        | Some l -> l.description_text
        | None -> (
            match List.assoc_opt "Promise" plan.sections with
            | Some p -> Lfm_lang.Markdown.plain_text ~lang (List.hd (String.split_on_char '\n' p))
            | None -> "")
      in
      let author = if author <> "" then author else plan.author in
      (* The copyright page, at the back where a reader never has to pass it: author and year,
         publisher and the subject's notice. How the book was made is declared to the stores
         (listing.md's AI section), which ask for it; no store or law asks for it in the book. *)
      let imprint =
        List.filter (( <> ) "")
          [
            (if author = "" then ""
             else
               Printf.sprintf "\xc2\xa9 %s %s" (String.sub (modified dir [ Plan.file ]) 0 4) author);
            publisher;
            plan.notice;
          ]
      in
      (* Each chapter as XHTML, rendered once for the EPUB and the print, on every core. *)
      let chapters =
        if errors || texts = [] then []
        else
          Lfm_par.map
            (Option.value par ~default:Lfm_par.sequential)
            (fun (t : Chapters.text) ->
              let m = Lfm_lang.Markdown.Book.render ~lang t.source in
              {
                Pages.n = t.row.n;
                title = (if m.title = "" then t.row.title else m.title);
                body = m.body;
              })
            texts
      in
      let epub, epub_findings =
        if errors || texts = [] then (None, [])
        else
          build ~lang ~author ~publisher ~description ~imprint ~matter ~dir ~shown plan texts
            chapters complete
      in
      (* Print once the book is whole: writing a chapter stays a fast compile. *)
      let paper_pages = ref 0 in
      let printed, print_findings =
        if errors || (not complete) || epub = None then ([], [])
        else
          match
            let side front =
              List.filter_map
                (fun ((m : Plan.matter), (r : Lfm_lang.Markdown.Book.t)) ->
                  if m.front = front then Some (m.part, r.body) else None)
                matter
            in
            Pages.print ~lang ~title:plan.title ~subtitle:plan.subtitle ~author ~imprint
              ~front:(side true) ~back:(side false) ~base:dir ~trim:plan.trim
              ~css:(Option.value (read dir "book.css") ~default:"")
              chapters
          with
          | Ok p ->
              paper_pages := p.pages;
              ( [
                  (slug plan.title ^ ".pdf", p.screen, "the PDF, with contents, outline and links");
                  ( "paperback-interior.pdf",
                    p.paperback,
                    Printf.sprintf "the paperback interior, %s, %d pages" plan.trim p.pages );
                ],
                [] )
          | Error e ->
              ( [],
                [
                  Rule.at Book_rules.epub
                    (shown ^ "/" ^ Plan.file)
                    ~line:1
                    ("The book could not be printed: " ^ e)
                    ~fix:
                      (if String.starts_with ~prefix:"the PDF is not accessible" e then
                         "Fix what it names in the chapters or book.css: a font that has every \
                          character the book sets, text in every heading and link, alternative \
                          text on every image."
                       else "Report this to lfm with the book.");
                ] )
      in
      let cover_problems = ref [] in
      let files =
        match (epub, listing) with
        | Some (name, bytes), Some l when complete && not blocked ->
            let store_cover, wraps =
              match cover with
              | Some (cname, path, Ok (cbytes, info)) ->
                  ( (match Cover.store path info cbytes with
                    | Ok jpg ->
                        [
                          ( Stores.cover_file,
                            jpg,
                            Printf.sprintf "the store cover, RGB JPEG, %d by %d pixels" info.width
                              info.height );
                        ]
                    | Error e ->
                        cover_problems :=
                          ("The store cover could not be made: " ^ e) :: !cover_problems;
                        []),
                    if !paper_pages = 0 then []
                    else
                      List.filter_map
                        (fun formula ->
                          match
                            Cover.wrap ~lang ~title:plan.title ~author ~back:l.back_cover ~trim
                              ~pages:!paper_pages ~formula ~cover:cname ~base:dir
                              ~css:(Option.value (read dir "book.css") ~default:"")
                          with
                          | Ok (pdf, spine) ->
                              Some
                                ( Stores.wrap_file formula,
                                  pdf,
                                  Printf.sprintf
                                    "the paperback's one-piece cover for %s: back, a %.3f in \
                                     spine, front, with bleed"
                                    (if formula = "kdp" then "KDP" else "Lulu")
                                    spine )
                          | Error e ->
                              cover_problems :=
                                ("The paperback cover could not be laid out: " ^ e)
                                :: !cover_problems;
                              None)
                        (Stores.wraps ?only:stores ~generated ()) )
              | _ -> ([], [])
            in
            Stores.package ?only:stores ~title:plan.title ~listing:l
              (((name, bytes, "the ebook, EPUB 3 with accessibility metadata") :: printed)
              @ store_cover @ wraps)
        | Some e, _ -> e :: List.map (fun (n, b, _) -> (n, b)) printed
        | None, _ -> []
      in
      {
        dir;
        plan = Some plan;
        files;
        findings =
          all @ epub_findings @ listing_findings @ leak_findings @ cover_findings @ print_findings
          @ List.rev_map
              (fun e ->
                Rule.at Book_rules.cover (shown ^ "/images") ~line:1 e
                  ~fix:"Save the cover as an RGB JPEG or PNG of 1600 by 2560 pixels.")
              !cover_problems;
        next = List.find_opt (fun (r : Plan.row) -> r.status = Plan.Planned) plan.chapters;
        written = List.length texts;
        complete;
        measures = r.measures;
      }

(* What the plan and the ledger hold on one name: its cast and canon entries, and every ledger row
   that mentions it. *)
let show ~dir name =
  match load ~dir ~shown:folder () with
  | None -> Error (Printf.sprintf "%s/%s does not exist: write the concept first." folder Plan.file)
  | Some (_, plan, _, _, ledger) -> (
      let low = Utf8.lowercase (String.trim name) in
      let has s = low <> "" && Text.contains (Utf8.lowercase s) low in
      let cast = List.filter (fun (n, d) -> has n || has d) plan.cast in
      let canon = List.filter (fun (f, v, _) -> has f || has v) plan.canon in
      let rows =
        List.filter
          (fun (l : Ledger.row) ->
            has (String.concat " " ([ l.summary; l.changed; l.time ] @ l.opened @ l.closed)))
          (List.sort (fun (a : Ledger.row) b -> compare a.n b.n) ledger.rows)
      in
      match (cast, canon, rows) with
      | [], [], [] ->
          Error (Printf.sprintf "Neither the plan nor the ledger mentions %s." (Text.quote name))
      | _ ->
          let b = Buffer.create 2048 in
          let say fmt = Printf.bprintf b fmt in
          say "# %s\n\n" (String.trim name);
          if cast <> [] then begin
            say "## Cast\n\n";
            List.iter (fun (n, d) -> say "- %s: %s\n" n d) cast;
            say "\n"
          end;
          if canon <> [] then begin
            say "## Canon\n\n";
            List.iter (fun (f, v, src) -> say "- %s: %s (%s)\n" f v src) canon;
            say "\n"
          end;
          if rows <> [] then begin
            say "## Ledger\n\n";
            List.iter
              (fun (l : Ledger.row) ->
                say "- %d. %s Changed: %s. Opened: %s. Closed: %s. %s\n" l.n l.summary l.changed
                  (String.concat "; " l.opened) (String.concat "; " l.closed) l.time)
              rows;
            say "\n"
          end;
          Ok (Buffer.contents b))

let packet ~lang ~dir ?row () =
  match load ~dir ~shown:folder () with
  | None -> Error (Printf.sprintf "%s/%s does not exist: write the concept first." folder Plan.file)
  | Some (_, plan, _, texts, ledger) -> (
      let lang = Option.value plan.language ~default:lang in
      let target =
        match row with
        | Some n -> List.find_opt (fun (r : Plan.row) -> r.n = n) plan.chapters
        | None -> List.find_opt (fun (r : Plan.row) -> r.status = Plan.Planned) plan.chapters
      in
      match target with
      | None -> Error "Every chapter is written: run lfm compile for the whole-book findings."
      | Some r ->
          let b = Buffer.create 16384 in
          let say fmt = Printf.bprintf b fmt in
          let section name = Option.value (List.assoc_opt name plan.sections) ~default:"" in
          let total = List.length plan.chapters in
          say "# Next: chapter %d of %d, %s\n\n" r.n total (Text.quote r.title);
          say
            "Write it whole, about %d words, from this packet. The last section is this chapter's \
             plan.\n\n"
            r.words;
          say "## Voice\n\n%s\n\n" (section "Voice");
          (match Option.bind plan.sample (read dir) with
          | Some s -> say "### The voice sample\n\n%s\n\n" (String.trim s)
          | None -> ());
          say "## The book\n\n### Promise\n\n%s\n\n### Change\n\n%s\n\n### Spark\n\n%s\n\n"
            (section "Promise") (section "Change") (section "Spark");
          say "### Arc\n\n";
          List.iter
            (fun (a : Plan.beat) ->
              say "- %s, chapter %d%s: %s\n" a.beat a.chapter
                (if a.chapter = r.n then " (this one)" else "")
                a.what)
            plan.arc;
          say "\n";
          let rows = List.sort (fun (a : Ledger.row) b -> compare a.n b.n) ledger.rows in
          if rows <> [] then begin
            say "## So far\n\n";
            let k = List.length rows in
            List.iteri
              (fun i (l : Ledger.row) ->
                if i >= k - 2 then
                  say "- %d. %s Changed: %s. Opened: %s. Closed: %s. %s\n" l.n l.summary l.changed
                    (String.concat "; " l.opened) (String.concat "; " l.closed) l.time
                else say "- %d. %s\n" l.n l.summary)
              rows;
            say "\n"
          end;
          let scope = r.on_stage @ List.map fst (Ledger.open_threads ledger) in
          let relevant name =
            List.exists (fun s -> Text.contains s name || Text.contains name s) scope
          in
          say "## Who and what\n\n";
          List.iter (fun (n, d) -> if relevant n then say "- %s: %s\n" n d) plan.cast;
          List.iter (fun (f, v, _) -> if relevant f then say "- %s: %s\n" f v) plan.canon;
          say "\n";
          (match Ledger.open_threads ledger with
          | [] -> ()
          | l ->
              say "## Open threads\n\n";
              List.iter (fun (t, n) -> say "- %s (since chapter %d)\n" t n) l;
              say "\n");
          (match Continuity.absent ~narrator:plan.narrator plan.cast rows with
          | [] -> ()
          | away ->
              say "## Absent for %d chapters or more\n\n" Continuity.absent_after;
              List.iter
                (fun (n, last) ->
                  match last with
                  | Some k -> say "- %s, last in chapter %d\n" n k
                  | None -> say "- %s, in no chapter yet\n" n)
                away;
              say "\n");
          let earlier = List.filter (fun (t : Chapters.text) -> t.row.n < r.n) texts in
          let sources = List.map (fun (t : Chapters.text) -> t.source) earlier in
          (match (Continuity.worn sources, List.rev earlier) with
          | [], [] -> ()
          | phrases, recent ->
              say
                "## Already used\n\n\
                 Do not reach for these again; find what only this chapter has.\n\n";
              List.iter (fun (g, n) -> say "- \"%s\" (%d times)\n" g n) phrases;
              List.iteri
                (fun i (t : Chapters.text) ->
                  if i < 5 then
                    say "- Chapter %d opened: %s\n" t.row.n
                      (Text.quote (Continuity.first_sentence ~lang t.source)))
                recent;
              say "\n");
          (match List.rev earlier with
          | p :: _ ->
              say "## How chapter %d ended\n\n%s\n\n" p.row.n (Continuity.tail_words 1500 p.source)
          | [] -> ());
          say "## This chapter: %d, %s\n\n" r.n (Text.quote r.title);
          say "- Change: %s\n- Resists: %s\n- On stage: %s\n- Words: about %d (%d to %d)\n" r.change
            r.resists (String.concat ", " r.on_stage) r.words
            (int_of_float (float_of_int r.words *. (1. -. Plan.tolerance)))
            (int_of_float (float_of_int r.words *. (1. +. Plan.tolerance)));
          say
            "\n\
             Before writing: note the obvious version of this chapter, then two only this book \
             could have, and write the one that is not obvious.\n";
          Ok (Buffer.contents b))

let product ?par ?(id = "book") (c : Lfm_deliver.Context.t) =
  let dir = Lfm_deliver.Context.folder c id in
  if not (Fs.exists (Filename.concat dir Plan.file)) then None
  else
    let i = Lfm_deliver.Context.input c id in
    (* A book sells in stores unless it says otherwise; its author is checked as its own. *)
    let settings, problems =
      if i.config = None then ({ Lfm_deliver.Settings.lang = i.lang; sell = Shops; path = None }, [])
      else
        Lfm_deliver.Settings.read ~kind:"book" ~config:Book_rules.config ~default:Shops
          ~seller:false i
    in
    let lang = settings.lang in
    let stores =
      match Lfm_deliver.Context.get c [ "deliverables"; id; "stores" ] with
      | Some { value = Array l; _ } ->
          Some
            (List.filter_map
               (fun (v : Lfm_site.Config.t) -> match v.value with String s -> Some s | _ -> None)
               l)
      | _ -> None
    in
    let b =
      check ?par ?stores ?copy:c.copy
        ?author:(Lfm_deliver.Context.string c [ "deliverables"; id; "author" ])
        ?publisher:(Lfm_deliver.Context.seller c) ~lang:(Lang_tag.primary lang) ~dir ~shown:dir ()
    in
    let title, editions, step =
      match b.plan with
      | None -> ("book", [], None)
      | Some plan ->
          ( plan.title,
            [ ("chapters written", b.written); ("chapters planned", List.length plan.chapters) ],
            match b.next with
            | Some (r : Plan.row) ->
                Some
                  (Printf.sprintf
                     "write chapter %d of %d, %s, about %d words, from its context packet: lfm \
                      book next %s; redraft what warnings name once, then move on"
                     r.n (List.length plan.chapters) (Lfm_base.Text.quote r.title) r.words
                     (Filename.dirname (Filename.dirname b.dir)))
            (* Written, but no store package yet: the listing and the cover are left. *)
            | None when b.complete && not (List.mem_assoc "README.md" b.files) ->
                Some
                  (Printf.sprintf
                     "every chapter is written: write %s/%s for the stores and design the cover, \
                      then compile"
                     folder Lfm_deliver.Shop_listing.file)
            | None -> None )
    in
    (* What a reader downloads: the EPUB and the screen PDF, never the paperback's print files. *)
    let goods =
      let w = Lfm_deliver.Words.for_lang lang in
      let pick suffix =
        List.find_opt
          (fun (n, _) ->
            Filename.check_suffix n suffix && not (String.starts_with ~prefix:"paperback" n))
          b.files
      in
      match (b.plan, pick ".epub") with
      | Some plan, Some (epub, epub_bytes) ->
          Some
            (Lfm_deliver.Goods.v ~name:plan.title
               ?version:(Lfm_deliver.Context.string c [ "deliverables"; id; "version" ])
               ~byline:plan.author
               ~about:(if plan.subtitle = "" then [] else [ plan.subtitle ])
               ~summary:plan.subtitle
               ~facts:
                 [
                   Printf.sprintf "EPUB%s, %d %s"
                     (if pick ".pdf" = None then "" else ", PDF")
                     (List.length plan.chapters) w.chapters;
                 ]
               ~cover:(fun () ->
                 match Cover.find dir with
                 | Some (_, p) -> (
                     match Cover.probe p with
                     | Ok (image, info) when info.height > 0 ->
                         Some
                           {
                             Lfm_deliver.Goods.image;
                             ratio = float_of_int info.width /. float_of_int info.height;
                           }
                     | _ -> None)
                 | None -> None)
               ~schema:"Book"
               ({
                  Lfm_deliver.Goods.name = epub;
                  bytes = epub_bytes;
                  label = "EPUB";
                  note = w.epub_note;
                }
               ::
               (match pick ".pdf" with
               | Some (pdf, bytes) -> [ { name = pdf; bytes; label = "PDF"; note = w.pdf_note } ]
               | None -> [])))
      | _ -> None
    in
    let stores = settings.sell = Shops in
    Some
      (Lfm_deliver.Product.v c ~id ~kind:Book ~name:title ~settings ?goods
         ~distribution:(if stores then b.files else [])
         ~editions ~stores ?step (problems @ b.findings))

(* ── Tests ── *)

let%fixture in_book files f =
  Fs.with_temp_tree "lfm-book" (fun dir ->
      List.iter
        (fun (name, body) ->
          let p = Filename.concat dir name in
          Fs.write_atomic p body)
        files;
      f dir)

let%fixture concept () =
  String.concat "\n"
    [
      "# Book: Test";
      "## Book";
      "Kind: fiction";
      "Title: \"Test\"";
      "## Reader";
      "Leser.";
      "Not for: Niemand.";
      "## Promise";
      "Ein Jahr.";
      "Won't cover: Magie.";
      "## Change";
      "Whose: Marie";
      "Before: allein.";
      "After: zu zweit.";
      "## Spark";
      "Idee.";
      "- Obvious: a - struck: b";
      "- Obvious: c - struck: d";
      "## Cast";
      "- Marie: Sachbearbeiterin";
      "- Thomas: Nachbar";
      "## Canon";
      "| Fact | Value | Source |";
      "| --- | --- | --- |";
      "| Marie | 47 | invented |";
      "## Arc";
      "| Beat | Chapter | What happens |";
      "| --- | --- | --- |";
      "| Opening | 1 | a |";
      "| Turn | 1 | b |";
      "| Worst | 2 | c |";
      "| Climax | 2 | d |";
      "| Ending | 2 | e |";
      "## Voice";
      "Person: third, close";
      "Tense: past";
      "Sample: [voice](voice.md)";
      "## Chapters";
      "| # | Title | Change | Resists | On stage | Words | File | Status |";
      "| --- | --- | --- | --- | --- | --- | --- | --- |";
      "| 1 | Eins | Marie zieht ein | Der Vermieter | Marie | 600 | [01](chapters/01.md) | draft |";
      "| 2 | Zwei | Marie bleibt | Thomas zögert | Marie, Thomas | 600 | [02](chapters/02.md) | \
       planned |";
      "";
    ]

let%fixture chapter_one () =
  "# Eins\n\n"
  ^ String.concat " "
      (List.init 70 (fun i -> Printf.sprintf "Marie trug die Kiste %d die Treppe hinauf." i))

let%fixture ledger closed =
  "# Ledger: Test\n\n\
   ## Chapters\n\n\
   | # | Summary | Changed | Opened | Closed | Time |\n\
   | --- | --- | --- | --- | --- | --- |\n\
   | 1 | Marie zieht ein und trägt Kisten. | Marie wohnt im dritten Stock | Der Schlüssel | "
  ^ closed ^ " | Montag |\n"

let%test "a book folder: clean when plan, chapter, sample and ledger agree; the next chapter is 2" =
  in_book
    [
      ("concept.md", concept ());
      ("voice.md", "Marie sah auf.");
      ("chapters/01.md", chapter_one ());
      ("ledger.md", ledger "");
    ]
    (fun dir ->
      let s = check ~lang:"de" ~dir ~shown:"deliverables/book" () in
      s.findings = [] && s.written = 1 && (not s.complete)
      && match s.next with Some r -> r.n = 2 | None -> false)

let%test "a name the row puts on stage and the chapter never shows is book.chapter-cast's warning" =
  let both =
    Text.replace_all (concept ()) ~sub:"| Marie | 600 | [01]" ~by:"| Marie, Thomas | 600 | [01]"
  in
  in_book
    [
      ("concept.md", both);
      ("voice.md", "Marie sah auf.");
      ("chapters/01.md", chapter_one ());
      ("ledger.md", ledger "");
    ]
    (fun dir ->
      let s = check ~lang:"de" ~dir ~shown:"deliverables/book" () in
      List.map (fun (d : Diagnostic.t) -> (Rule_id.to_string d.rule, d.severity)) s.findings
      = [ ("book.chapter-cast", Severity.Warning) ])

let%test
    "a written chapter without a ledger row, a thread closed before it opened, a missing sample" =
  in_book
    [
      ("concept.md", concept ());
      ("chapters/01.md", chapter_one ());
      ("ledger.md", ledger "Der Brief");
    ]
    (fun dir ->
      let s = check ~lang:"de" ~dir ~shown:"deliverables/book" () in
      let msgs = List.map (fun (d : Diagnostic.t) -> d.message) s.findings in
      List.exists (fun m -> Text.contains m "closes \"Der Brief\"") msgs
      && List.exists (fun m -> Text.contains m "voice sample voice.md does not exist") msgs)

let%test
    "the packet: voice sample first, the ledger, open threads, the previous ending, this row last" =
  in_book
    [
      ("concept.md", concept ());
      ("voice.md", "Marie sah auf.");
      ("chapters/01.md", chapter_one ());
      ("ledger.md", ledger "");
    ]
    (fun dir ->
      match packet ~lang:"de" ~dir () with
      | Error _ -> false
      | Ok p ->
          let at s = Option.value (Text.find p s) ~default:(-1) in
          at "Marie sah auf." > 0
          && at "## So far" > at "Marie sah auf."
          && at "Der Schlüssel (since chapter 1)" > at "## So far"
          && at "## How chapter 1 ended" > at "## Open threads"
          && at "## This chapter: 2" > at "## How chapter 1 ended"
          && Text.contains p "Resists: Thomas zögert")

let%test "matter: a short front note goes before chapter one; a long one warns; a missing file errs"
    =
  let matter =
    "## Matter\n\
     | Part | Place | File |\n\
     | --- | --- | --- |\n\
     | Vorbemerkung | front | [note](matter/note.md) |\n\
     | Dank | back | [dank](matter/dank.md) |\n"
  in
  let long = "# Vorbemerkung\n\n" ^ String.concat " " (List.init 200 (fun _ -> "Wort")) in
  let run note =
    in_book
      ([
         ("concept.md", concept () ^ matter);
         ("voice.md", "Marie sah auf.");
         ("chapters/01.md", chapter_one ());
         ("ledger.md", ledger "");
       ]
      @
      match note with
      | Some n -> [ ("matter/note.md", n); ("matter/dank.md", "# Dank\n\nDanke.") ]
      | None -> [])
      (fun dir -> check ~lang:"de" ~dir ~shown:"deliverables/book" ())
  in
  let short = run (Some "# Vorbemerkung\n\nDie Orte gibt es.") in
  (* The tiny test book's plan is a large share of it: that warning is not this test's. *)
  let rules (s : state) =
    List.filter (( <> ) "book.plan")
      (List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) s.findings)
  in
  rules short = []
  && (match short.files with [ (_, epub) ] -> Text.contains epub "matter01.xhtml" | _ -> false)
  && rules (run (Some long)) = [ "book.matter-length" ]
  && List.mem "book.matter" (rules (run None))

let%test
    "a finished book in stores: a PNG cover becomes the store JPEG and each paperback's wrap; no \
     cover or no back text errs [budget 1500ms: three whole books printed, one with its covers]" =
  let done_concept =
    Text.replace_all (concept ()) ~sub:"[02](chapters/02.md) | planned"
      ~by:"[02](chapters/02.md) | draft"
  in
  let two =
    "# Zwei\n\n"
    ^ String.concat " "
        (List.init 70 (fun i -> Printf.sprintf "Thomas sah Marie an, dann nickte er %d." i))
  in
  let ledger =
    ledger "" ^ "| 2 | Thomas nickt, Marie bleibt. | Marie bleibt | | Der Schlüssel | Dienstag |\n"
  in
  let listing back =
    "# Listing: Test\n\
     ## Title\n\
     Test: ein Roman über einen Umzug und einen Nachbarn\n\
     ## Description\n"
    ^ String.concat " " (List.init 12 (fun _ -> "Marie zieht in den dritten Stock und bleibt."))
    ^ "\n"
    ^ (if back then
         "## Back cover\nMarie zieht ein. Thomas zögert.\n\nEin Jahr später bleibt sie.\n"
       else "")
    ^ "## Tags\n\
       - Roman\n\
       ## Price\n\
       4.99 EUR\n\
       ## AI\n\
       - Text: generated\n\
       - Images: none\n\
       - Tools: Codex (gpt-6.3-astra)\n"
  in
  let run ~cover ~back =
    in_book
      [
        ("concept.md", done_concept);
        ("voice.md", "Marie sah auf.");
        ("chapters/01.md", chapter_one ());
        ("chapters/02.md", two);
        ("ledger.md", ledger);
        ("listing.md", listing back);
        ( "images/cover.svg",
          "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1600\" height=\"2560\"><rect \
           width=\"1600\" height=\"2560\" fill=\"#345\"/></svg>" );
      ]
      (fun dir ->
        let img = Filename.concat dir "images" in
        if cover then
          ignore
            (Lfm_native.Image.encode ~emit:Lfm_base.Fs.install
               [
                 {
                   Lfm_native.Image.src = Filename.concat img "cover.svg";
                   outs =
                     [
                       ( (),
                         Lfm_native.Image.out ~kind:Lfm_native.Image.Png ~width:1600 ~height:2560
                           (Filename.concat img "cover.png") );
                     ];
                   fonts = [];
                   images = None;
                 };
               ]);
        Fs.rm_rf (Filename.concat img "cover.svg");
        check ~lang:"de" ~dir ~shown:"deliverables/book" ~stores:[ "kdp"; "lulu"; "apple" ] ())
  in
  let errors (s : state) =
    List.filter_map
      (fun (d : Diagnostic.t) ->
        if d.severity = Severity.Error then Some (Rule_id.to_string d.rule) else None)
      s.findings
  in
  let full = run ~cover:true ~back:true in
  let names = List.map fst full.files in
  let epub = List.find (fun (n, _) -> Filename.check_suffix n ".epub") full.files |> snd in
  errors full = []
  && (not (Text.contains epub "Mit KI geschrieben."))
  && Text.contains (List.assoc "stores/kdp.md" full.files) "text generated, images none"
  && List.exists
       (fun (d : Diagnostic.t) ->
         Text.contains d.message "no author yet" && Rule_id.to_string d.rule = "book.author")
       full.findings
  && List.mem "cover.jpg" names
  && List.mem "paperback-cover-kdp.pdf" names
  && List.mem "paperback-cover-lulu.pdf" names
  && String.starts_with ~prefix:"\xff\xd8" (List.assoc "cover.jpg" full.files)
  && (not (Text.contains (List.assoc "stores/apple.md" full.files) "paperback-cover"))
  && Text.contains (List.assoc "stores/kdp.md" full.files) "paperback-cover-kdp.pdf"
  && (not (Text.contains (List.assoc "stores/kdp.md" full.files) "paperback-cover-lulu.pdf"))
  && errors (run ~cover:false ~back:true) = [ "book.cover" ]
  && errors (run ~cover:true ~back:false) = [ "book.cover" ]

let%test
    "a disclaimer in the front matter is deliver.meta; Notice: goes on the copyright page [budget \
     150ms: an unzip process]" =
  let matter =
    "## Matter\n\
     | Part | Place | File |\n\
     | --- | --- | --- |\n\
     | Start Here | front | [s](matter/s.md) |\n"
  in
  let run ~notice note =
    in_book
      [
        ( "concept.md",
          Text.replace_all (concept ()) ~sub:"Title: \"Test\""
            ~by:
              ("Title: \"Test\""
              ^ if notice then "\nNotice: Marie und Thomas sind erfunden." else "")
          ^ matter );
        ("voice.md", "Marie sah auf.");
        ("chapters/01.md", chapter_one ());
        ("ledger.md", ledger "");
        ("matter/s.md", "# Start Here\n\n" ^ note);
      ]
      (fun dir -> check ~lang:"en" ~dir ~shown:"deliverables/book" ())
  in
  let rules (s : state) =
    List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) s.findings
  in
  let slop =
    run ~notice:false
      "This guide provides general education for US residential renters, not legal advice. If you \
       already have deductions, start with chapter five."
  in
  let clean = run ~notice:true "If you already have deductions, start with chapter five." in
  List.mem "deliver.meta" (rules slop)
  && (not (List.mem "deliver.meta" (rules clean)))
  &&
  match clean.files with
  | [ (_, epub) ] -> (
      match Lfm_testkit.unzip epub with
      | Some files ->
          List.exists (fun (_, b) -> Text.contains b "Marie und Thomas sind erfunden.") files
      | None -> false)
  | _ -> false

let%test "AI and hedges are errors on every surface a buyer reads: listing, cover, Notice:, title" =
  let run ~leaky =
    in_book
      [
        ( "concept.md",
          Text.replace_all (concept ()) ~sub:"Title: \"Test\""
            ~by:
              (if leaky then
                 "Title: \"Test: The AI Edition\"\nNotice: Der Text wurde mit KI erstellt."
               else "Title: \"Test\"\nNotice: Personen und Orte sind frei erfunden.") );
        ("voice.md", "Marie sah auf.");
        ("chapters/01.md", chapter_one ());
        ("ledger.md", ledger "");
        ( "listing.md",
          "# Listing: Test\n## Title\nTest\n## Description\n"
          ^ (if leaky then "Ein Roman. Dieses Buch ersetzt keine Beratung.\n"
             else "Ein Roman über einen Umzug.\n")
          ^ "## AI\n- Text: generated\n- Images: none\n- Tools: Codex\n" );
        ( "cover.html",
          "<html><style>\n.ai{color:red}\n</style><body><h1>Test</h1>"
          ^ (if leaky then "<p>Written by AI</p>" else "<p>Marie West</p>")
          ^ "</body></html>" );
      ]
      (fun dir -> check ~lang:"de" ~dir ~shown:"deliverables/book" ())
  in
  let meta (s : state) =
    List.filter_map
      (fun (d : Diagnostic.t) ->
        match d.location with
        | Some { file; at = Some { line; _ } }
          when List.mem (Rule_id.to_string d.rule) [ "deliver.meta" ] ->
            Some (Filename.basename file, line)
        | _ -> None)
      s.findings
    |> List.sort compare
  in
  meta (run ~leaky:false) = []
  && meta (run ~leaky:true)
     = [ ("concept.md", 4); ("concept.md", 5); ("cover.html", 3); ("listing.md", 5) ]

let%test "a first-person narrator named in the ledger is never missing from the chapter" =
  let first = Text.replace_all (concept ()) ~sub:"Person: third, close" ~by:"Person: first" in
  let one =
    "# Eins\n\n"
    ^ String.concat " "
        (List.init 70 (fun i -> Printf.sprintf "Ich trug die Kiste %d die Treppe hinauf." i))
  in
  in_book
    [
      ("concept.md", first);
      ("voice.md", "Ich sah auf.");
      ("chapters/01.md", one);
      ("ledger.md", ledger "");
    ]
    (fun dir ->
      let s = check ~lang:"de" ~dir ~shown:"deliverables/book" () in
      not
        (List.exists
           (fun (d : Diagnostic.t) -> Text.contains d.message "never mentions")
           s.findings))

let%test "show: a name's cast and canon entries and the ledger rows that mention it" =
  in_book
    [
      ("concept.md", concept ());
      ("voice.md", "Marie sah auf.");
      ("chapters/01.md", chapter_one ());
      ("ledger.md", ledger "");
    ]
    (fun dir ->
      (match show ~dir "marie" with
        | Ok s ->
            Text.contains s "- Marie: Sachbearbeiterin"
            && Text.contains s "- Marie: 47 (invented)"
            && Text.contains s "- 1. Marie zieht ein"
            && not (Text.contains s "Thomas")
        | Error _ -> false)
      && (match show ~dir "Thomas" with
        | Ok s -> Text.contains s "## Cast" && not (Text.contains s "## Ledger")
        | Error _ -> false)
      && Result.is_error (show ~dir "Zorro"))

let%test
    "an EPUB takes the print's faces its text uses, with their licence; fonts of its own replace \
     them" =
  let part body = { Epub.title = "Eins"; body; kind = `Chapter 1 } in
  let names (_, assets) = List.map fst assets in
  let plain = epub_fonts ~dir:"/nonexistent" ~css:"" [ part "<p>Text.</p>" ] in
  let emphasis =
    epub_fonts ~dir:"/nonexistent" ~css:"" [ part "<p><em>a</em> <strong>b</strong></p>" ]
  in
  let count body = List.length (names (epub_fonts ~dir:"/nonexistent" ~css:"" [ part body ])) in
  let nested = epub_fonts ~dir:"/nonexistent" ~css:"" [ part "<h2>x <em>y</em></h2>" ] in
  count "<p><strong>a <em>b</em></strong></p>" = 5
  && count "<p><em>a <strong>b</strong></em></p>" = 5
  && count "<h2>x</h2><p><em>y</em></p>" = 4
  && count "<p><strong>a</strong></p><blockquote>b</blockquote>" = 4
  && names plain = [ "fonts/Lora-Regular.ttf"; "fonts/Lora-Bold.ttf"; "fonts/OFL.txt" ]
  && Text.contains (fst plain) "font-family:\"Lora\""
  && names emphasis
     = [ "fonts/Lora-Regular.ttf"; "fonts/Lora-Bold.ttf"; "fonts/Lora-Italic.ttf"; "fonts/OFL.txt" ]
  && List.length (names nested) = 5
  && in_book
       [ ("book.css", ""); ("fonts/own.woff2", "wOF2") ]
       (fun dir ->
         let css = "@font-face{font-family:Own;src:url(\"fonts/own.woff2\")}" in
         epub_fonts ~dir ~css [ part "<p>x</p>" ] = ("", [ ("fonts/own.woff2", "wOF2") ]))

open Lfm_base
module S = Lfm_lang.Split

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
        try max acc (Unix.stat (Filename.concat dir f)).st_mtime with Unix.Unix_error _ -> acc)
      0. files
  in
  let tm = Unix.gmtime t in
  Printf.sprintf "%04d-%02d-%02dT%02d:%02d:%02dZ" (tm.tm_year + 1900) (tm.tm_mon + 1) tm.tm_mday
    tm.tm_hour tm.tm_min tm.tm_sec

let images dir =
  let d = Filename.concat dir "images" in
  match Sys.readdir d with
  | names ->
      List.sort compare (Array.to_list names)
      |> List.filter_map (fun n ->
          if n.[0] = '.' then None else Option.map (fun b -> (n, b)) (Fs.read (Filename.concat d n)))
  | exception Sys_error _ -> []

let build ~lang ~author ~publisher ~description ~imprint ~matter ~dir ~shown (plan : Plan.t)
    (texts : Chapters.text list) complete =
  let side front =
    List.filter_map
      (fun ((m : Plan.matter), (r : Markdown.t)) ->
        if m.front = front then
          Some { Epub.title = m.part; body = r.body; kind = (if front then `Front else `Back) }
        else None)
      matter
  in
  let parts =
    side true
    @ List.map
        (fun (t : Chapters.text) ->
          let m = Markdown.render ~lang t.source in
          {
            Epub.title = (if m.title = "" then t.row.title else m.title);
            body = m.body;
            kind = `Chapter t.row.n;
          })
        texts
    @ side false
  in
  let imgs = images dir in
  let cover =
    List.find_map
      (fun (n, _) -> if Filename.remove_extension n = "cover" then Some n else None)
      imgs
  in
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
      css = Option.value (Fs.read (Filename.concat dir "book.css")) ~default:"";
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

let check ?par ?known ?(author = "") ?(publisher = "") ?stores ~lang ~dir ~shown () =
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
      let fiction = plan.kind = Plan.Fiction and ai = Leak.about_ai ~lang plan in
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
        Leak.findings ~file:at ~what:"The concept's Book section"
          (Leak.scan ~lang ~fiction ~ai ~hedges:true (only [ "Title"; "Subtitle"; "Author" ]))
        @ Leak.findings ~file:at ~what:"Notice:"
            (Leak.scan ~lang ~fiction ~ai ~hedges:false (only [ "Notice" ]))
        @
        if author = "" then []
        else
          Leak.findings ~file:"lfm.json" ~what:"The author"
            (Leak.scan ~lang ~fiction ~ai ~hedges:true author)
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
                let r = Markdown.render ~lang src in
                match Chapters.first_heading src with
                | Some (h, _) when Text.equal_ci h m.part ->
                    let words = Chapters.words src in
                    let long =
                      if m.front && words > max_front_note then
                        [
                          Rule.at Book_rules.matter ~severity:Severity.Warning
                            (shown ^ "/" ^ m.mfile)
                            ~line:1
                            (Printf.sprintf "%s runs %d words before chapter one." m.part words)
                            ~fix:
                              "Say it in a few lines; readers skip long notes before chapter one.";
                        ]
                      else []
                    in
                    let talk =
                      Leak.findings
                        ~file:(shown ^ "/" ^ m.mfile)
                        ~what:m.part
                        (Leak.scan ~lang ~fiction ~ai ~hedges:true src)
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
              Lfm_deliver.Shop_listing.check ~lang
                ~file:(shown ^ "/" ^ Lfm_deliver.Shop_listing.file)
                ~offer:None text
            in
            (Some l, ds)
        | _ -> (None, [])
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
            Rule.at Book_rules.concept ~severity:Severity.Warning
              (shown ^ "/" ^ Plan.file)
              ~line:1 "The book has no author yet; stores print the name on every listing."
              ~fix:
                "Ask the owner, and write it as Author: in the Book section or                  \
                 deliverables.book.author in lfm.json."
            :: cover_findings
        | _ -> cover_findings
      in
      (* What buyers read before the book: the listing (store page, EPUB description, back
         cover) without its AI section, which exists to say it, and the cover's own text. *)
      let leak_findings =
        let blank_from ~open_ ~close text =
          (* Blanks every line from one that holds [open_] to one that holds [close], keeping the
             line count. *)
          let inside = ref false in
          String.split_on_char '\n' text
          |> List.map (fun l ->
              let low = String.lowercase_ascii (String.trim l) in
              if !inside then (
                if close low then inside := false;
                "")
              else if open_ low then (
                inside := not (close low);
                "")
              else l)
          |> String.concat "\n"
        in
        (match read dir Lfm_deliver.Shop_listing.file with
          | Some text ->
              Leak.findings
                ~file:(shown ^ "/" ^ Lfm_deliver.Shop_listing.file)
                ~what:"The listing"
                (Leak.scan ~lang ~fiction ~ai ~hedges:true
                   (blank_from
                      ~open_:(fun l -> l = "## ai")
                      ~close:(fun l -> String.starts_with ~prefix:"## " l && l <> "## ai")
                      text))
          | None -> [])
        @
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
            Leak.findings ~file:(shown ^ "/cover.html") ~what:"The cover"
              (Leak.scan ~lang ~fiction ~ai ~hedges:true (Buffer.contents b))
        | None -> []
      in
      let blocked =
        List.exists
          (fun (d : Diagnostic.t) -> d.severity = Severity.Error)
          (listing_findings @ cover_findings @ leak_findings)
      in
      (* The store description, else the promise's first line: never the plan's fields. *)
      let description =
        match listing with
        | Some l -> l.description
        | None -> (
            match List.assoc_opt "Promise" plan.sections with
            | Some p -> List.hd (String.split_on_char '\n' p)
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
      let epub, epub_findings =
        if errors || texts = [] then (None, [])
        else
          build ~lang ~author ~publisher ~description ~imprint ~matter ~dir ~shown plan texts
            complete
      in
      (* Print once the book is whole: writing a chapter stays a fast compile. IngramSpark's
         interior only when its package is built: dated with the sources, as the EPUB is. *)
      let paper_pages = ref 0 in
      let x1a =
        match listing with
        | Some _ when (not blocked) && Stores.x1a ?only:stores ~generated () ->
            Some
              (modified dir (Plan.file :: List.map (fun (t : Chapters.text) -> t.row.file) texts))
        | _ -> None
      in
      let x1a_file = ref [] in
      let printed, print_findings =
        if errors || (not complete) || epub = None then ([], [])
        else
          let parts =
            List.map
              (fun (t : Chapters.text) ->
                let m = Markdown.render ~lang t.source in
                {
                  Pages.n = t.row.n;
                  title = (if m.title = "" then t.row.title else m.title);
                  body = m.body;
                })
              texts
          in
          match
            let side front =
              List.filter_map
                (fun ((m : Plan.matter), (r : Markdown.t)) ->
                  if m.front = front then Some (m.part, r.body) else None)
                matter
            in
            Pages.print ~lang ~title:plan.title ~subtitle:plan.subtitle ~author ~imprint
              ~front:(side true) ~back:(side false) ?x1a ~base:dir ~trim:plan.trim
              ~css:(Option.value (read dir "book.css") ~default:"")
              parts
          with
          | Ok p ->
              paper_pages := p.pages;
              let at ?severity m ~fix =
                Rule.at Book_rules.epub ?severity (shown ^ "/" ^ Plan.file) ~line:1 m ~fix
              in
              let x1a_findings =
                match p.x1a with
                | None -> []
                | Some x ->
                    Option.iter
                      (fun pdf ->
                        x1a_file :=
                          [
                            ( Stores.x1a_file "ingramspark",
                              pdf,
                              Printf.sprintf
                                "the paperback interior for IngramSpark, black and white, \
                                 PDF/X-1a:2001, %s, %d pages"
                                plan.trim p.pages );
                          ])
                      x.pdf;
                    List.map
                      (fun e ->
                        at
                          ("IngramSpark's interior is not written: " ^ e)
                          ~fix:"Report this to lfm with the book: lfm writes this file.")
                      x.problems
                    @ List.map
                        (fun n ->
                          at ~severity:Severity.Warning
                            (String.capitalize_ascii n ^ ".")
                            ~fix:
                              "Look at those pages in paperback-interior-ingramspark.pdf; where \
                               they print wrong, make what is transparent opaque and set text in \
                               black (#000) in book.css or the images. The other prints keep their \
                               colours.")
                        x.notes
              in
              ( [
                  (slug plan.title ^ ".pdf", p.screen, "the PDF, with contents, outline and links");
                  ( Stores.interior_file,
                    p.paperback,
                    Printf.sprintf "the paperback interior, %s, %d pages" plan.trim p.pages );
                ],
                x1a_findings )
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
              @ !x1a_file @ store_cover @ wraps)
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

(* The last [n] words of a text, from a paragraph's start. *)
let tail_words n source =
  let paras = Lfm_lang.Prose.paragraphs source in
  let rec take acc count = function
    | [] -> acc
    | p :: rest ->
        let c = S.word_count p in
        if count + c > n && acc <> [] then acc else take (p :: acc) (count + c) rest
  in
  String.concat "\n\n" (take [] 0 (List.rev paras))

(* Phrases of five words used three times or more in the written chapters: what to avoid next. *)
let worn texts =
  let counts = Hashtbl.create 1024 in
  List.iter
    (fun t ->
      let ws = Array.of_list (List.map Lfm_lang.Freq.normalise (S.words t)) in
      for i = 0 to Array.length ws - 5 do
        let g = String.concat " " (Array.to_list (Array.sub ws i 5)) in
        Hashtbl.replace counts g (1 + Option.value (Hashtbl.find_opt counts g) ~default:0)
      done)
    texts;
  Hashtbl.fold (fun g n acc -> if n >= 3 then (g, n) :: acc else acc) counts []
  |> List.sort (fun (a, x) (b, y) -> compare (y, a) (x, b))
  |> List.filteri (fun i _ -> i < 10)

let first_sentence ~lang source =
  match
    List.filter
      (fun (b : Lfm_lang.Prose.block) -> S.word_count b.text >= 4)
      (Lfm_lang.Prose.of_markdown source)
  with
  | b :: _ -> ( match S.sentence_texts ~lang b.text with s :: _ -> s | [] -> b.text)
  | [] -> ""

(* How many of the latest ledger rows a cast member may miss before the packet names them as absent
   (rewrite/book.md §6: "anyone absent for a long time"). Five: the packet already looks back five
   chapters for repeated openings, and a person gone that long has left a reader's working memory of
   the book; a shorter book names nobody, since five chapters there are most of it. *)
let absent_after = 5

(* Whether a ledger row mentions a name: any of its words, in any column. *)
let mentions name (l : Ledger.row) =
  let low =
    Utf8.lowercase (String.concat " " ([ l.summary; l.changed; l.time ] @ l.opened @ l.closed))
  in
  List.exists
    (fun w -> String.length w >= 2 && Text.contains low (Utf8.lowercase w))
    (Lfm_lang.Split.words name)

(* Cast members no ledger row has mentioned in the last {!absent_after} chapters, with the last
   chapter that did (None: none yet). The narrator is "I" and never named, so never absent. *)
let absent ~narrator cast (rows : Ledger.row list) =
  let k = List.length rows in
  if k < absent_after then []
  else
    let recent = List.filteri (fun i _ -> i >= k - absent_after) rows in
    List.filter_map
      (fun (n, _) ->
        if Some n = narrator || List.exists (mentions n) recent then None
        else
          Some
            ( n,
              List.fold_left
                (fun last (l : Ledger.row) -> if mentions n l then Some l.n else last)
                None rows ))
      cast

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
          (match absent ~narrator:plan.narrator plan.cast rows with
          | [] -> ()
          | away ->
              say "## Absent for %d chapters or more\n\n" absent_after;
              List.iter
                (fun (n, last) ->
                  match last with
                  | Some k -> say "- %s, last in chapter %d\n" n k
                  | None -> say "- %s, in no chapter yet\n" n)
                away;
              say "\n");
          let earlier = List.filter (fun (t : Chapters.text) -> t.row.n < r.n) texts in
          let sources = List.map (fun (t : Chapters.text) -> t.source) earlier in
          (match (worn sources, List.rev earlier) with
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
                      (Text.quote (first_sentence ~lang t.source)))
                recent;
              say "\n");
          (match List.rev earlier with
          | p :: _ -> say "## How chapter %d ended\n\n%s\n\n" p.row.n (tail_words 1500 p.source)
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

(* ── Tests ── *)

let%fixture in_book files f =
  Lfm_testkit.with_temp_dir "lfm-book" (fun dir ->
      List.iter
        (fun (name, body) ->
          let p = Filename.concat dir name in
          (try Unix.mkdir (Filename.dirname p) 0o755
           with Unix.Unix_error (Unix.EEXIST, _, _) -> ());
          Out_channel.with_open_bin p (fun oc -> output_string oc body))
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
  && List.mem "book.matter" (rules (run (Some long)))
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
       - Tools: Codex (gpt-6.3-astra)\n\
       - Statement: Mit KI geschrieben.\n"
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
            (Lfm_native.Image.encode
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
        Sys.remove (Filename.concat img "cover.svg");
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
  && List.exists (fun (d : Diagnostic.t) -> Text.contains d.message "no author yet") full.findings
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
    "IngramSpark's package gets its black-and-white PDF/X-1a interior, and no other channel does; \
     generated text gets none [budget 1500ms: two whole books printed with their covers]" =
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
  let listing text =
    "# Listing: Test\n\
     ## Title\n\
     Test: ein Roman über einen Umzug und einen Nachbarn\n\
     ## Description\n"
    ^ String.concat " " (List.init 12 (fun _ -> "Marie zieht in den dritten Stock und bleibt."))
    ^ "\n\
       ## Back cover\n\
       Marie zieht ein. Thomas zögert.\n\n\
       ## Tags\n\
       - Roman\n\
       ## Price\n\
       4.99 EUR\n\
       ## AI\n\
       - Text: " ^ text
    ^ "\n- Images: none\n- Tools: Codex (gpt-6.3-astra)\n- Statement: Mit KI geschrieben.\n"
  in
  let run text =
    in_book
      [
        ("concept.md", done_concept);
        ("voice.md", "Marie sah auf.");
        ("chapters/01.md", chapter_one ());
        ("chapters/02.md", two);
        ("ledger.md", ledger);
        ("listing.md", listing text);
        ( "images/cover.svg",
          "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1600\" height=\"2560\"><rect \
           width=\"1600\" height=\"2560\" fill=\"#345\"/></svg>" );
      ]
      (fun dir ->
        let img = Filename.concat dir "images" in
        ignore
          (Lfm_native.Image.encode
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
        Sys.remove (Filename.concat img "cover.svg");
        check ~lang:"de" ~dir ~shown:"deliverables/book" ~author:"Ann Autorin"
          ~stores:[ "kdp"; "ingramspark" ] ())
  in
  let x1a = Stores.x1a_file "ingramspark" in
  let assisted = run "assisted" in
  let guide k = List.assoc ("stores/" ^ k ^ ".md") assisted.files in
  let errors (s : state) =
    List.filter (fun (d : Diagnostic.t) -> d.severity = Severity.Error) s.findings
  in
  let generated = run "generated" in
  errors assisted = []
  && (match List.assoc_opt x1a assisted.files with
    | Some pdf -> String.starts_with ~prefix:"%PDF-1.3" pdf && Text.contains pdf "PDF/X-1a:2001"
    | None -> false)
  && Text.contains (guide "ingramspark") ("`" ^ x1a ^ "`")
  && (not (Text.contains (guide "ingramspark") "`paperback-interior.pdf`"))
  && (not (Text.contains (guide "kdp") x1a))
  && Text.contains (guide "kdp") "`paperback-interior.pdf`"
  && List.mem_assoc "paperback-interior.pdf" assisted.files
  && errors generated = []
  && (not (List.mem_assoc x1a generated.files))
  && List.mem_assoc "paperback-interior.pdf" generated.files

let%test "a disclaimer in the front matter is book.meta; Notice: goes on the copyright page" =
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
  List.mem "book.meta" (rules slop)
  && (not (List.mem "book.meta" (rules clean)))
  &&
  match clean.files with
  | [ (_, epub) ] -> Text.contains epub "Marie und Thomas sind erfunden."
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
          ^ "## AI\n\
             - Text: generated\n\
             - Images: none\n\
             - Tools: Codex\n\
             - Statement: Mit KI geschrieben.\n" );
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
        | Some { file; at = Some { line; _ } } when Rule_id.to_string d.rule = "book.meta" ->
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

let%test "absent: cast no ledger row names in the last five chapters, with where they were last" =
  let row n summary =
    { Ledger.n; summary; changed = ""; opened = []; closed = []; time = ""; line = n }
  in
  let rows =
    List.init 6 (fun i -> row (i + 1) (if i = 0 then "Marie und Thomas ziehen ein." else "Marie."))
  in
  let cast = [ ("Marie", "x"); ("Thomas Berg", "y"); ("Ana", "z"); ("Ich", "w") ] in
  absent ~narrator:(Some "Ich") cast rows = [ ("Thomas Berg", Some 1); ("Ana", None) ]
  && absent ~narrator:None cast (List.filteri (fun i _ -> i < 4) rows) = []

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

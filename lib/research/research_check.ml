(* The research checks (section 12). A layer is one folder of research files: a site's _research/ or
   a page's research/. Each layer's own files are checked for format and substance where they are;
   the balance rules, the minimums and the summary judge the research a page stands on: its site's
   layer and its own, together. *)
open Lfm_base
module R = Research

let format =
  Rule.define "research.format" ~severity:Severity.Warning ~fixed:true
    ~help:
      "Warns for research files that do not follow the format of the lfm-research skill. Every \
       heading, field and ID in human-voices.md and competitor-analysis.md is parsed: batch \
       headings, voice and peer headings, quote blocks, source URLs, peer facts and the grid \
       table. A malformed entry cannot be cited reliably and usually means text was paraphrased or \
       merged. Fix the named line to match the format lfm skills research prints; quote lines \
       always start with \">\"."
    "Research files follow the exact format of the lfm-research skill."

let substance =
  Rule.define "research.substance" ~severity:Severity.Warning ~fixed:true
    ~help:
      "Warns for research entries that are implausible: dates in the future or out of order, \
       sources fetched outside their batch without import provenance, the same quote or the same \
       competitor recorded twice (in a page's research or its site's), leftover template \
       placeholders, and a competitor grid that no longer adds up to the number of peers. These \
       are the traces of copied, invented or stale entries. Correct the entry from its source, \
       delete a duplicate added in this session, or recount the grid."
    "Research entries are plausible: real dates, no duplicates, no template placeholders."

let balance =
  Rule.define "research.balance" ~severity:Severity.Warning ~fixed:true
    ~help:
      "Warns when the research a page stands on (its site's _research/ and its own research/) \
       misses its minimums or is dominated by one source: 60 voices from 5 platforms and 12 \
       competitor pages, no platform above 40% of the voices, no single day holding 30% of the \
       dated voices. A narrow sample makes every design decision rest on one corner of the market. \
       Collect more from underrepresented platforms. When the market is truly that small, name the \
       shortfall in a batch heading: it halves the minimums, never lower, and never the dominance \
       limits."
    "The research a page stands on meets its minimums and is not dominated by one source."

type layer = {
  layer : R.layer;
  dir : string;  (** The folder of the files. *)
  voices : R.voices option;  (** [None]: the file is absent. *)
  competitors : R.competitors option;
}

let voices_path l = Filename.concat l.dir R.voices_file
let competitors_path l = Filename.concat l.dir R.competitors_file
let finding rule file line message hint = Rule.at rule file ~line message ~fix:hint

(* ── Dates ── *)

(* Tomorrow in UTC may already be today somewhere. *)
let calendar_limit today = Day.add today 1

let date_window ~add ~today ~label ~batch ~line day =
  let hint = "Use the actual " ^ String.lowercase_ascii label ^ " date during this batch." in
  match day with
  | None -> ()
  | Some d -> (
      if d > calendar_limit today then
        add substance line (label ^ " date " ^ Day.to_string d ^ " is in the future.") hint;
      match batch with
      | Some b when d < Day.add b (-1) || d > Day.add b 7 ->
          add substance line
            (Printf.sprintf "%s %s, outside its batch of %s." label (Day.to_string d)
               (Day.to_string b))
            hint
      | _ -> ())

let dates ~add ~today ~batch ~line ~posted ~fetched =
  date_window ~add ~today ~label:"Fetched" ~batch ~line fetched;
  let future = match posted with Some p -> p > calendar_limit today | None -> false in
  if future then
    add substance line "Posted date is in the future."
      "Copy the date the source shows, or write unknown.";
  match (posted, fetched) with
  | Some p, Some f when (not future) && p > f ->
      add substance line "Posted after it was fetched."
        "One of the two dates is wrong; check the source."
  | _ -> ()

let import ~add ~today ~batch ~line ~fetched (imp : R.import) =
  date_window ~add ~today ~label:"Imported" ~batch ~line (Some imp.date);
  match fetched with
  | Some f when f > imp.date ->
      add substance line "Fetched after it was imported."
        "Keep the original fetch date and use the actual import date."
  | _ -> ()

(* ── One layer's own files ── *)

let placeholders =
  [
    "<exact text>";
    "<platform>";
    "<place>";
    "<project>";
    "<name>";
    "https://source.url";
    "https://peer.url";
    "<query>";
    "<trigger>";
  ]

let placeholder s = List.find_opt (Text.contains s) placeholders

(* A source on a domain reserved for documentation and tests (Href.reserved_host): no real post or
   page lives there, so the entry was made up. *)
let made_up ~add ~line url =
  let host = match Href.parse url with Ok u -> Href.host_string u | Error _ -> "" in
  if Href.reserved_host host then
    add substance line
      ("Source " ^ url ^ " is on a domain reserved for examples; no real post lives there.")
      "Link the page where the item can be reopened, or remove the entry: research is only what \
       someone really wrote or a page really shows."

(* One file's IDs, all of its layer and kind. *)
let sequence ~add entries =
  let seen = Hashtbl.create 64 in
  List.iteri
    (fun k ((id : R.Id.t), line) ->
      if Hashtbl.mem seen id then
        add format line
          (R.Id.to_string id ^ " is used twice.")
          "IDs are never reused; give the later entry the next free number."
      else if id.n <> k + 1 then
        add format line
          (Printf.sprintf "Expected %s here, found %s."
             (R.Id.to_string (R.Id.make id.layer id.kind (k + 1)))
             (R.Id.to_string id))
          "IDs continue without gaps across batches and are never renumbered once cited.";
      Hashtbl.replace seen id ())
    entries

(* A quote compared case- and spacing-blind: reposts differ in little more. *)
let quote_key q =
  let b = Buffer.create (String.length q) in
  String.iter
    (fun c -> if Text.is_space c then Buffer.add_char b ' ' else Buffer.add_char b c)
    (Utf8.lowercase q);
  String.concat " " (List.filter (( <> ) "") (String.split_on_char ' ' (Buffer.contents b)))

let url_key u =
  let u = Utf8.lowercase u in
  if String.ends_with ~suffix:"/" u then String.sub u 0 (String.length u - 1) else u

let trigger (b : R.batch) = match b.mode with R.Ongoing t -> t | R.From_zero -> ""

let own_voices ~add ~today (v : R.voices) =
  let quotes = Hashtbl.create 64 in
  List.iter
    (fun (e : R.voice) ->
      (* An import keeps its original fetch date, outside the batch that imported it. *)
      let batch =
        match e.imported with
        | Some imp ->
            import ~add ~today ~batch:e.batch ~line:e.line ~fetched:e.fetched imp;
            None
        | None -> e.batch
      in
      dates ~add ~today ~batch ~line:e.line ~posted:(Option.map fst e.posted) ~fetched:e.fetched;
      (match placeholder (String.concat " " [ e.quote; e.platform; e.place; e.url ]) with
      | Some p ->
          add substance e.line
            ("Template placeholder " ^ p ^ " left in an entry.")
            "Replace it with the real text or source, or remove the entry."
      | None -> ());
      made_up ~add ~line:e.line e.url;
      let key = quote_key e.quote in
      if key <> "" then
        match Hashtbl.find_opt quotes key with
        | Some first ->
            add substance e.line
              ("Same quote as " ^ R.Id.to_string first ^ ".")
              "Keep the original source once; reposts are not new voices."
        | None -> Hashtbl.replace quotes key e.id)
    v.entries;
  sequence ~add (List.map (fun (e : R.voice) -> (e.id, e.line)) v.entries);
  List.iter
    (fun (b : R.batch) ->
      match placeholder (String.concat " " [ b.queries; b.unreachable; trigger b ]) with
      | Some p ->
          add substance b.line
            ("Template placeholder " ^ p ^ " left in a batch heading.")
            "Write the actual queries and unreachable platforms."
      | None -> ())
    v.batches

let own_competitors ~add ~today (c : R.competitors) =
  let urls = Hashtbl.create 32 in
  List.iter
    (fun (p : R.peer) ->
      let batch =
        match p.imported with
        | Some imp ->
            import ~add ~today ~batch:p.batch ~line:p.line ~fetched:p.fetched imp;
            None
        | None -> p.batch
      in
      dates ~add ~today ~batch ~line:p.line ~posted:None ~fetched:p.fetched;
      (match List.filter (fun f -> not (List.mem_assoc f p.facts)) R.peer_fields with
      | [] -> ()
      | missing ->
          add format p.line
            (Printf.sprintf "%s lacks %s." (R.Id.to_string p.id) (String.concat ", " missing))
            "Record every fact on its own \"- Fact: value\" line; write none when the page shows \
             nothing.");
      (match placeholder (String.concat " " (p.name :: p.url :: List.map snd p.facts)) with
      | Some ph ->
          add substance p.line
            ("Template placeholder " ^ ph ^ " left in an entry.")
            "Replace it with what the page shows."
      | None -> ());
      made_up ~add ~line:p.line p.url;
      let key = url_key p.url in
      match Hashtbl.find_opt urls key with
      | Some first ->
          add substance p.line
            ("Same page as " ^ R.Id.to_string first ^ ".")
            "Analyze each competitor once; later changes belong in an ongoing batch as a new entry \
             only if the page changed."
      | None -> Hashtbl.replace urls key p.id)
    c.entries;
  sequence ~add (List.map (fun (p : R.peer) -> (p.id, p.line)) c.entries);
  match List.rev c.entries with
  | [] -> ()
  | last :: _ ->
      (if c.grid = [] then
         add format last.line "Peers without a grid."
           "Add \"### Grid after this batch\" with one | Fact | Value | Peers | row per value."
       else
         let sums = Hashtbl.create 10 in
         List.iter
           (fun (r : R.grid_row) ->
             Hashtbl.replace sums r.column
               (r.peers + Option.value ~default:0 (Hashtbl.find_opt sums r.column)))
           c.grid;
         let n = List.length c.entries in
         List.iter
           (fun f ->
             let s = Option.value ~default:0 (Hashtbl.find_opt sums f) in
             if s <> n then
               add substance c.grid_line
                 (Printf.sprintf "Grid counts %d peers for %s; the file has %d." s f n)
                 "Recount the grid across all peers after every batch.")
           R.peer_fields);
      if String.trim c.baseline = "" then
        add format last.line "Peers without a baseline."
          "Add \"### Baseline\" with one paragraph naming the most frequent value per fact.";
      if c.gaps = [] then
        add format last.line "Peers without gaps." "Add \"### Gaps\" listing values no peer uses."

(* A layer read from its texts: the parse, and the findings of its own files. *)
let read ~today ~layer ~dir ?voices ?competitors () =
  let findings = ref [] in
  let at file rule line message hint =
    findings := finding rule file line message hint :: !findings
  in
  let vfile = Filename.concat dir R.voices_file
  and cfile = Filename.concat dir R.competitors_file in
  let voices =
    Option.map
      (fun text ->
        let v, ps = R.parse_voices ~layer text in
        List.iter (fun (p : R.problem) -> at vfile format p.line p.message p.hint) ps;
        own_voices ~add:(at vfile) ~today v;
        v)
      voices
  in
  let competitors =
    Option.map
      (fun text ->
        let c, ps = R.parse_competitors ~layer text in
        List.iter (fun (p : R.problem) -> at cfile format p.line p.message p.hint) ps;
        own_competitors ~add:(at cfile) ~today c;
        c)
      competitors
  in
  ({ layer; dir; voices; competitors }, List.rev !findings)

(* Anything in a research folder besides its two files: never read, so never evidence. *)
let strays ~dir names =
  List.filter_map
    (fun n ->
      if n = R.voices_file || n = R.competitors_file || (n <> "" && n.[0] = '.') then None
      else
        Some
          (Rule.at format (Filename.concat dir n)
             (Printf.sprintf "%s holds only %s and %s; %s is never read." (Filename.basename dir)
                R.voices_file R.competitors_file n)
             ~fix:
               "Move it out: design decisions belong in concept.md, drafts and notes outside the \
                research folder."))
    (List.sort compare names)

(* ── The research a page stands on ── *)

type stack = { site : layer option; page : layer }

let layers s = Option.to_list s.site @ [ s.page ]

let shortfalls s =
  List.concat_map
    (fun (l : layer) ->
      List.filter_map
        (fun (b : R.batch) -> if b.shortfall = "" then None else Some b.shortfall)
        ((match l.voices with Some v -> v.batches | None -> [])
        @ match l.competitors with Some c -> c.batches | None -> []))
    (layers s)
  |> List.fold_left (fun acc s -> if List.mem s acc then acc else acc @ [ s ]) []

(* The nearest layer (the page's before the site's) whose file has a batch: where a finding about the
   whole research is reported, so the agent finds it in the file it is adding to. *)
let nearest s has = List.find_opt has (s.page :: Option.to_list s.site)

(* Balance, minimums and cross-layer duplicates of the research one page stands on. *)
let stands_on stack =
  let findings = ref [] in
  let add rule file line message hint =
    findings := finding rule file line message hint :: !findings
  in
  (* A shortfall lowers the minimums to half, never further: an agent's own note is no waiver for
     a sample a quarter of the size (a codex run stopped at 15 voices behind one, 2026-12-11). *)
  let waived = shortfalls stack <> [] in
  let floor n = if waived then (n + 1) / 2 else n in
  let min_voices = floor R.min_voices
  and min_platforms = floor R.min_platforms
  and min_peers = floor R.min_peers in
  let voices =
    List.concat_map (fun l -> match l.voices with Some v -> v.entries | None -> []) (layers stack)
  in
  let peers =
    List.concat_map
      (fun l -> match l.competitors with Some c -> c.entries | None -> [])
      (layers stack)
  in
  let page = stack.page in
  (* A page repeating its site's research. *)
  (match stack.site with
  | Some site ->
      let quotes = Hashtbl.create 64 and urls = Hashtbl.create 32 in
      Option.iter
        (fun (v : R.voices) ->
          List.iter (fun (e : R.voice) -> Hashtbl.replace quotes (quote_key e.quote) e.id) v.entries)
        site.voices;
      Option.iter
        (fun (c : R.competitors) ->
          List.iter (fun (p : R.peer) -> Hashtbl.replace urls (url_key p.url) p.id) c.entries)
        site.competitors;
      Option.iter
        (fun (v : R.voices) ->
          List.iter
            (fun (e : R.voice) ->
              match Hashtbl.find_opt quotes (quote_key e.quote) with
              | Some id when quote_key e.quote <> "" ->
                  add substance (voices_path page) e.line
                    ("Same quote as " ^ R.Id.to_string id ^ " of the site.")
                    "The site's research already holds it, and every page stands on it; remove it \
                     here."
              | _ -> ())
            v.entries)
        page.voices;
      Option.iter
        (fun (c : R.competitors) ->
          List.iter
            (fun (p : R.peer) ->
              match Hashtbl.find_opt urls (url_key p.url) with
              | Some id ->
                  add substance (competitors_path page) p.line
                    ("Same page as " ^ R.Id.to_string id ^ " of the site.")
                    "The site's research already analyzes it, and every page stands on it; remove \
                     it here."
              | None -> ())
            c.entries)
        page.competitors
  | None -> ());
  let vbatches l = match l.voices with Some v -> v.batches | None -> [] in
  let cbatches l = match l.competitors with Some c -> c.batches | None -> [] in
  (match nearest stack (fun l -> vbatches l <> []) with
  | None -> ()
  | Some at ->
      let file = voices_path at and line = (List.hd (vbatches at)).line in
      let platforms = Hashtbl.create 16 in
      let days = Hashtbl.create 64 and dated = ref 0 in
      List.iter
        (fun (e : R.voice) ->
          let k = Utf8.lowercase e.platform in
          Hashtbl.replace platforms k (1 + Option.value ~default:0 (Hashtbl.find_opt platforms k));
          match e.posted with
          | Some (d, `Day) ->
              incr dated;
              Hashtbl.replace days d (1 + Option.value ~default:0 (Hashtbl.find_opt days d))
          | _ -> ())
        voices;
      let total = List.length voices and np = Hashtbl.length platforms in
      if total < min_voices || np < min_platforms then
        add balance file line
          (Printf.sprintf
             "%d voices from %d platforms; the research this page stands on needs %d from %d%s."
             total np min_voices min_platforms
             (if waived then ", half the minimums, which a shortfall lowers them to at most" else ""))
          (if waived then "Collect more, preferring platforms not yet covered."
           else
             "Collect more, preferring platforms not yet covered, or, where the market is truly \
              that small, add \"\xc2\xb7 shortfall: <what and why>\" to the batch heading: it \
              halves the minimums.");
      if total >= 10 then
        List.iter
          (fun (name, n) ->
            if n * 5 > total * 2 then
              add balance file line
                (Printf.sprintf "%d of %d voices (%d%%) come from %s." n total
                   (100 * n / total)
                   name)
                "Keep any one platform at or below 40% so one corner of the market cannot dominate.")
          (List.sort compare (List.of_seq (Hashtbl.to_seq platforms)));
      if !dated >= 10 then
        List.iter
          (fun (d, n) ->
            if n * 10 > !dated * 3 then
              add balance file line
                (Printf.sprintf "%d of %d dated voices were posted on %s." n !dated
                   (Day.to_string d))
                "One thread or campaign dominates; spread across sources and time.")
          (List.sort compare (List.of_seq (Hashtbl.to_seq days))));
  (match nearest stack (fun l -> cbatches l <> []) with
  | Some at when List.length peers < min_peers ->
      add balance (competitors_path at) (List.hd (cbatches at)).line
        (Printf.sprintf "%d peers; the research this page stands on needs %d." (List.length peers)
           min_peers)
        "Add pages the buyer compares against, including some that rank in search."
  | _ -> ());
  (* Design needs both files: research with one side filled is reported at the empty side. *)
  if voices <> [] && peers = [] then
    add balance (competitors_path page) 1 "Voices are collected but no competitor is analyzed yet."
      "Visit the pages buyers compare against and record them; design needs both files.";
  if peers <> [] && voices = [] then
    add balance (voices_path page) 1 "Competitors are analyzed but no voice is collected yet."
      "Collect verbatim buyer voices; design needs both files.";
  List.rev !findings

(* ── The summary ── *)

type summary = {
  shortfalls : string list;
  voices : int;
  peers : int;
  batches : int;
  platforms : (string * int) list;  (** By voice count, largest first. *)
  dated : int;
  oldest : Day.t option;
  newest : Day.t option;
  recent : int;  (** Voices posted within a year of the latest fetch. *)
  latest : Day.t option;  (** The latest batch. *)
}

let empty s = s.voices = 0 && s.peers = 0

let maxo l =
  List.fold_left (fun acc d -> match acc with Some m when m >= d -> acc | _ -> Some d) None l

let mino l =
  List.fold_left (fun acc d -> match acc with Some m when m <= d -> acc | _ -> Some d) None l

let summary stack =
  let layers = layers stack in
  let voices =
    List.concat_map
      (fun (l : layer) -> match l.voices with Some v -> v.entries | None -> [])
      layers
  in
  let peers =
    List.concat_map
      (fun (l : layer) -> match l.competitors with Some c -> c.entries | None -> [])
      layers
  in
  let batches =
    List.concat_map
      (fun (l : layer) ->
        (match l.voices with Some v -> v.batches | None -> [])
        @ match l.competitors with Some c -> c.batches | None -> [])
      layers
  in
  let counts = Hashtbl.create 16 and names = Hashtbl.create 16 in
  List.iter
    (fun (e : R.voice) ->
      let k = Utf8.lowercase e.platform in
      Hashtbl.replace counts k (1 + Option.value ~default:0 (Hashtbl.find_opt counts k));
      if not (Hashtbl.mem names k) then Hashtbl.replace names k e.platform)
    voices;
  let platforms =
    Hashtbl.fold (fun k n acc -> (Hashtbl.find names k, n) :: acc) counts []
    |> List.sort (fun (a, n) (b, m) -> if n <> m then compare m n else compare a b)
  in
  let posted = List.filter_map (fun (e : R.voice) -> Option.map fst e.posted) voices in
  let fetched = maxo (List.filter_map (fun (e : R.voice) -> e.fetched) voices) in
  let recent d = match fetched with Some f -> d >= Day.add_years f (-1) | None -> true in
  {
    shortfalls = shortfalls stack;
    voices = List.length voices;
    peers = List.length peers;
    batches = List.length batches;
    platforms;
    dated = List.length posted;
    oldest = mino posted;
    newest = maxo posted;
    recent = List.length (List.filter recent posted);
    latest = maxo (List.map (fun (b : R.batch) -> b.date) batches);
  }

(* ── Tests (Go lfm's research tests, carried over) ── *)

let%fixture today () = Option.get (Day.of_ymd 2026 10 20)

let%fixture good_voices =
  "# Human voices: Night shift sleep\n\n\
   ## Batch 2026-10-17 \xc2\xb7 from zero \xc2\xb7 queries: \"night shift sleep\", \"can't sleep \
   after nights\" \xc2\xb7 unreachable: Instagram (login wall)\n\n\
   | Metric | Value | Source |\n\
   | --- | --- | --- |\n\
   | members | 120k | https://www.reddit.com/r/nightshift/ |\n\n\
   ### V001 \xc2\xb7 Reddit (r/nightshift) \xc2\xb7 buyer \xc2\xb7 posted 2026-03-02 \xc2\xb7 \
   fetched 2026-10-17 \xc2\xb7 via fetch\n\
   > Blackout curtains changed my life.\n\
   >\n\
   > ### This line is part of the quote \xc2\xb7 not a heading\n\
   <https://www.reddit.com/r/nightshift/comments/abc/>\n\n\
   ### V002 \xc2\xb7 TikTok \xc2\xb7 creator \xc2\xb7 posted unknown \xc2\xb7 fetched 2026-10-18 \
   \xc2\xb7 via browser\n\
   > POV: you're asleep at 3pm and the doorbell rings\n\
   <https://www.tiktok.com/@nurse/video/123>\n\
   Observer note: selfie video in a dark bedroom, caption box at the top.\n"

let%fixture good_competitors =
  "# Competitor analysis: Night shift sleep\n\n\
   ## Batch 2026-10-17 \xc2\xb7 from zero\n\n\
   ### P001 \xc2\xb7 Sleep app \xc2\xb7 https://www.sleepnights.app/ \xc2\xb7 fetched 2026-10-17 \
   \xc2\xb7 via browser\n\
   - Opening: \"Sleep better on nights\"; phone mockup; \"Download\"\n\
   - Palette: navy, white\n\
   - Type: one sans\n\
   - Imagery: app screenshots\n\
   - Motion: none\n\
   - Mechanism: app with schedule\n\
   - Proof: store rating\n\
   - Price: subscription\n\
   - Tone: calm\n\
   - Takeaway: none\n\n\
   ### Grid after this batch\n\n\
   | Column | Value | Peers |\n\
   | --- | --- | --- |\n\
   | Opening | promise plus app mockup | 1 |\n\
   | Palette | navy | 1 |\n\
   | Type | one sans | 1 |\n\
   | Imagery | screenshots | 1 |\n\
   | Motion | none | 1 |\n\
   | Mechanism | app | 1 |\n\
   | Proof | rating | 1 |\n\
   | Price | subscription | 1 |\n\
   | Tone | calm | 1 |\n\
   | Takeaway | none | 1 |\n\n\
   ### Baseline\n\n\
   Navy app pages that promise better sleep.\n\n\
   ### Gaps\n\n\
   - printable tools\n"

(* One standalone page's research, checked whole. *)
let%fixture check ?(today = today ()) ?voices ?competitors () =
  let l, own = read ~today ~layer:R.Page ~dir:"research" ?voices ?competitors () in
  let stack = { site = None; page = l } in
  (own @ stands_on stack, summary stack, l)

let%fixture found (ds, _, _) rule text =
  List.exists
    (fun (d : Diagnostic.t) -> d.rule = Rule.id rule && (text = "" || Text.contains d.message text))
    ds

let%fixture replace s a b =
  match Text.find s a with
  | Some i ->
      String.sub s 0 i ^ b
      ^ String.sub s (i + String.length a) (String.length s - i - String.length a)
  | None -> s

let%test "valid files parse with no problem, quotes kept verbatim, the summary counted" =
  let v, vp = R.parse_voices good_voices and c, cp = R.parse_competitors good_competitors in
  let ds, s, _ = check ~voices:good_voices ~competitors:good_competitors () in
  vp = [] && cp = []
  && List.length v.batches = 1
  && List.length v.entries = 2
  && (List.hd v.entries).platform = "Reddit"
  && (List.hd v.entries).place = "r/nightshift"
  && (List.hd v.entries).quote
     = "Blackout curtains changed my life.\n\n\
        ### This line is part of the quote \xc2\xb7 not a heading"
  && (List.nth v.entries 1).posted = None
  && (List.nth v.entries 1).observer <> ""
  && (List.hd v.batches).unreachable = "Instagram (login wall)"
  && List.length c.entries = 1
  && List.length c.grid = 10
  && c.baseline <> ""
  && List.length c.gaps = 1
  && List.assoc "Price" (List.hd c.entries).facts = "subscription"
  && List.for_all (fun (d : Diagnostic.t) -> d.rule = Rule.id balance) ds
  && s.voices = 2 && s.peers = 1
  && List.length s.platforms = 2
  && s.dated = 1 && s.recent = 1

let%test "CRLF line endings are read like LF" =
  snd (R.parse_voices (Text.replace_all good_voices ~sub:"\n" ~by:"\r\n")) = []

let%test "every format defect is named" =
  let v = good_voices and c = good_competitors in
  List.for_all
    (fun (text, want) -> found (check ~voices:text ()) format want)
    [
      (replace v "# Human voices: Night shift sleep" "# Voices", "must start with");
      (replace v "Batch 2026-10-17" "Batch 17.10.2026", "is not YYYY-MM-DD");
      (replace v "\xc2\xb7 from zero \xc2\xb7" "\xc2\xb7 first pass \xc2\xb7", "neither");
      (replace v " \xc2\xb7 unreachable: Instagram (login wall)" "", "lacks its queries");
      (replace v " \xc2\xb7 via fetch" "", "does not match the format");
      (replace v "\xc2\xb7 buyer \xc2\xb7" "\xc2\xb7 nurse \xc2\xb7", "Author type");
      (replace v "posted 2026-03-02" "posted March 2026", "Posted date");
      (replace v "via fetch" "via memory", "Fetch method");
      (replace v "### V001" "### V1", "is not V followed");
      (replace v "> POV: you're asleep at 3pm and the doorbell rings\n" "", "has no quote");
      (replace v "<https://www.tiktok.com/@nurse/video/123>\n" "", "no source URL");
      (replace v "<https://www.tiktok.com/@nurse/video/123>" "<tiktok>", "not an absolute web URL");
      (replace v "> POV:" "POV:", "Unexpected line");
      (replace v "### V002" "### V003", "Expected V002");
    ]
  && List.for_all
       (fun (text, want) -> found (check ~competitors:text ()) format want)
       [
         (replace c "- Tone: calm\n" "", "lacks Tone");
         (replace c "- Tone: calm" "- Mood: calm", "Unknown peer fact");
         ( replace c "- Palette: navy, white" "- Palette: navy \xc2\xb7 Type: sans",
           "also holds Type" );
         (replace c "| Tone | calm | 1 |" "| Tone | calm | one |", "Grid row");
         (replace c "Navy app pages that promise better sleep.\n" "", "without a baseline");
         (replace c "https://www.sleepnights.app/" "example.com", "not an absolute web URL");
       ]

let%test "implausible entries are named" =
  let v = good_voices and c = good_competitors in
  List.for_all
    (fun (voices, competitors, want) -> found (check ?voices ?competitors ()) substance want)
    [
      (Some (replace v "fetched 2026-10-18" "fetched 2026-12-01"), None, "in the future");
      (Some (replace v "posted 2026-03-02" "posted 2026-10-19"), None, "Posted after it was fetched");
      (Some (replace v "fetched 2026-10-18" "fetched 2025-01-01"), None, "outside its batch");
      (Some (replace v "> POV: you're asleep" "> <exact text>"), None, "placeholder");
      ( Some
          (replace v "> POV: you're asleep at 3pm and the doorbell rings"
             "> Blackout curtains changed my life.\n\
              >\n\
              > ### This line is part of the quote \xc2\xb7 not a heading"),
        None,
        "Same quote as V001" );
      ( None,
        Some (replace c "| Tone | calm | 1 |" "| Tone | calm | 3 |"),
        "Grid counts 3 peers for Tone" );
    ]

let%fixture voices_of ~platform ~posted n =
  let b = Buffer.create 4096 in
  Buffer.add_string b
    "# Human voices: X\n\n\
     ## Batch 2026-10-17 \xc2\xb7 from zero \xc2\xb7 queries: \"x\" \xc2\xb7 unreachable: none\n\n";
  for i = 1 to n do
    Printf.bprintf b
      "### V%03d \xc2\xb7 %s \xc2\xb7 buyer \xc2\xb7 posted %s \xc2\xb7 fetched 2026-10-17 \
       \xc2\xb7 via fetch\n\
       > voice number %d\n\
       <https://www.forum-espresso.net/%d>\n\n"
      i (platform i) (posted i) i i
  done;
  Buffer.contents b

let%test "balance: minimums, a dominant platform and a dominant day, across all batches" =
  let text =
    voices_of
      ~platform:(fun i -> if i > 15 then "Forum" else "Reddit")
      ~posted:(fun _ -> "2026-05-01")
      20
  in
  let ongoing =
    replace text "\xc2\xb7 from zero \xc2\xb7" "\xc2\xb7 ongoing: new reviews \xc2\xb7"
  in
  List.for_all
    (fun t ->
      let r = check ~voices:t () in
      found r balance "20 voices from 2 platforms"
      && found r balance "come from reddit"
      && found r balance "posted on 2026-05-01")
    [ text; ongoing ]

let%test "both files are needed, and a fetch tomorrow in UTC is today somewhere" =
  let voices =
    "# Human voices: X\n\n\
     ## Batch 2026-10-18 \xc2\xb7 ongoing: launch \xc2\xb7 queries: \"q\" \xc2\xb7 unreachable: \
     none\n\n\
     ### V001 \xc2\xb7 Reddit \xc2\xb7 buyer \xc2\xb7 posted 2026-10-01 \xc2\xb7 fetched \
     2026-10-18 \xc2\xb7 via fetch\n\
     > a voice\n\
     <https://www.forum-espresso.net/1>\n"
  in
  let late = Option.get (Day.of_ymd 2026 10 17) in
  let r = check ~today:late ~voices ~competitors:"# Competitor analysis: X\n" () in
  (not (found r substance "future"))
  && found r balance "no competitor"
  && found
       (check ~today:late
          ~competitors:"# Competitor analysis: X\n\n## Batch 2026-10-18 \xc2\xb7 from zero\n" ())
       balance "0 peers"
  && found
       (check ~today:late ~voices:(Text.replace_all voices ~sub:"2026-10-18" ~by:"2026-10-20") ())
       substance "future"

let%test "the files lfm init writes are clean and empty" =
  let ds, s, _ =
    check ~voices:"# Human voices: Tea shop\n" ~competitors:"# Competitor analysis: Tea shop\n" ()
  in
  ds = [] && empty s

let%test "a year, an adjacent author and a named shortfall" =
  let t = replace good_voices "posted 2026-03-02" "posted 2021" in
  let t = replace t "\xc2\xb7 creator \xc2\xb7" "\xc2\xb7 adjacent \xc2\xb7" in
  let t =
    replace t "unreachable: Instagram (login wall)"
      "unreachable: Instagram (login wall) \xc2\xb7 shortfall: niche has few public voices"
  in
  let v, ps = R.parse_voices t in
  ps = []
  && Option.map snd (List.hd v.entries).posted = Some `Year
  && (List.hd v.batches).shortfall = "niche has few public voices"
  && found (check ~voices:t ()) balance "half the minimums"
  && not (found (check ~voices:(replace t "posted 2021" "posted 2026-10") ()) substance "")

let%test "a shortfall in either file halves both minimums, never lower, and the summary shows it" =
  List.for_all
    (fun mode ->
      let v = Text.replace_all good_voices ~sub:"from zero" ~by:mode
      and c = Text.replace_all good_competitors ~sub:"from zero" ~by:mode in
      let r = check ~voices:v ~competitors:c () in
      found r balance "2 voices" && found r balance "1 peers"
      && List.for_all
           (fun waive_voices ->
             let note = "only two public discussions" in
             let add t =
               String.split_on_char '\n' t
               |> List.fold_left
                    (fun (acc, done_) l ->
                      if (not done_) && String.starts_with ~prefix:"## Batch " l then
                        (acc @ [ l ^ " \xc2\xb7 shortfall: " ^ note ], true)
                      else (acc @ [ l ], done_))
                    ([], false)
               |> fst |> String.concat "\n"
             in
             let voices = if waive_voices then add v else v
             and competitors = if waive_voices then c else add c in
             let ((_, s, _) as r) = check ~voices ~competitors () in
             (* Two voices and one peer are below half of the minimums too. *)
             found r balance "half the minimums"
             && found r balance (Printf.sprintf "needs %d." ((R.min_peers + 1) / 2))
             && s.shortfalls = [ note ])
           [ true; false ])
    [ "from zero"; "ongoing: refresh" ]

let%test "imports keep their original fetch date and are counted" =
  let v =
    replace good_voices "fetched 2026-10-18" "fetched 2025-01-01"
    ^ "Imported: 2026-10-17 from home V014\n"
  in
  let c =
    replace
      (replace good_competitors "fetched 2026-10-17" "fetched 2025-01-01")
      "- Opening:" "Imported: 2026-10-17 from home P003\n- Opening:"
  in
  let ((_, s, l) as r) = check ~voices:v ~competitors:c () in
  (not (found r format ""))
  && (not (found r substance "outside its batch"))
  && s.voices = 2 && s.peers = 1
  && (match l.voices with
    | Some vs -> (
        match (List.nth vs.entries 1).imported with
        | Some i -> i.origin = "home V014"
        | None -> false)
    | None -> false)
  && List.for_all
       (fun (a, b, want) -> found (check ~voices:(replace v a b) ~competitors:c ()) substance want)
       [
         ("Imported: 2026-10-17", "Imported: 2026-12-01", "future");
         ("Imported: 2026-10-17", "Imported: 2024-01-01", "Fetched after");
         ( "> POV: you're asleep at 3pm and the doorbell rings",
           "> Blackout curtains changed my life.\n\
            >\n\
            > ### This line is part of the quote \xc2\xb7 not a heading",
           "Same quote" );
       ]

let%test "a refresh is judged on the totals of every batch" =
  let v = Buffer.create 8192 and c = Buffer.create 8192 in
  Buffer.add_string v
    "# Human voices: X\n\
     ## Batch 2026-10-17 \xc2\xb7 ongoing: imported sample \xc2\xb7 queries: x \xc2\xb7 \
     unreachable: none\n";
  Buffer.add_string c
    "# Competitor analysis: X\n## Batch 2026-10-17 \xc2\xb7 ongoing: imported sample\n";
  for i = 1 to 61 do
    if i = 61 then
      Buffer.add_string v
        "## Batch 2026-10-18 \xc2\xb7 ongoing: new question \xc2\xb7 queries: x \xc2\xb7 \
         unreachable: none\n";
    Printf.bprintf v
      "### V%03d \xc2\xb7 Platform%d \xc2\xb7 buyer \xc2\xb7 posted unknown \xc2\xb7 fetched \
       2026-10-17 \xc2\xb7 via fetch\n\
       > unique %d\n\
       <https://www.forum-espresso.net/v%d>\n"
      i (i mod 5) i i
  done;
  for i = 1 to 13 do
    if i = 13 then Buffer.add_string c "## Batch 2026-10-18 \xc2\xb7 ongoing: new comparison\n";
    Printf.bprintf c
      "### P%03d \xc2\xb7 Peer \xc2\xb7 https://www.forum-espresso.net/p%d \xc2\xb7 fetched \
       2026-10-17 \xc2\xb7 via fetch\n"
      i i;
    List.iter (fun f -> Printf.bprintf c "- %s: none\n" f) R.peer_fields
  done;
  not (found (check ~voices:(Buffer.contents v) ~competitors:(Buffer.contents c) ()) balance "")

let%test "an invalid or repeated import line, and a duplicate peer behind an import" =
  List.for_all
    (fun t -> found (check ~competitors:t ()) format "")
    [
      replace good_competitors "- Opening:" "Imported: invalid\n- Opening:";
      replace good_competitors "- Opening:"
        "Imported: 2026-10-17 from home P001\nImported: 2026-10-17 from home P001\n- Opening:";
    ]
  && found
       (check
          ~competitors:
            (replace good_competitors "### Grid after this batch"
               "### P002 \xc2\xb7 Copy \xc2\xb7 https://www.sleepnights.app/ \xc2\xb7 fetched \
                2026-10-17 \xc2\xb7 via fetch\n\
                Imported: 2026-10-17 from home P001\n\n\
                ### Grid after this batch")
          ())
       substance "Same page as P001"

(* ── Fuzzed: any text, and texts stitched from real research lines ── *)

(* Lines of both files, shuffled and cut: the shapes a confused writer produces. *)
let%fixture stitched () =
  let pool =
    Array.of_list
      (String.split_on_char '\n'
         (good_voices ^ good_competitors
        ^ "Imported: 2026-10-17 from home V014\n|||\n### \n## Batch \n> \n<>\n- : \n"))
  in
  Fennec_hunt_prop.Gen.(
    map (String.concat "\n")
      (list_size (int_range 0 40)
         (oneof
            [
              map (fun i -> pool.(i)) (int_range 0 (Array.length pool - 1));
              string_size (int_range 0 20);
            ])))

let%prop
    "parsing and checking never raise, and every problem points inside the file [budget 400ms: 500 \
     texts]" =
  Fennec_hunt_prop.forall ~count:500 (stitched ()) (fun text ->
      let n = Array.length (Md.lines text) in
      let inside (ps : R.problem list) =
        List.for_all (fun (p : R.problem) -> p.line >= 1 && p.line <= n) ps
      in
      inside (snd (R.parse_voices text))
      && inside (snd (R.parse_competitors text))
      && inside (snd (R.parse_voices ~layer:R.Site text))
      &&
      (ignore (check ~voices:text ~competitors:text ());
       true))

(* ── Sites: research a page stands on is its site's and its own ── *)

let%fixture site_voices =
  "# Human voices: Site\n\n\
   ## Batch 2026-10-17 \xc2\xb7 from zero \xc2\xb7 queries: \"q\" \xc2\xb7 unreachable: none\n\n\
   ### SV001 \xc2\xb7 Reddit \xc2\xb7 buyer \xc2\xb7 posted unknown \xc2\xb7 fetched 2026-10-17 \
   \xc2\xb7 via fetch\n\
   > POV: you're asleep at 3pm and the doorbell rings\n\
   <https://www.forum-espresso.net/s1>\n"

let%test "site research uses SV and SP IDs; V001 there is a format finding" =
  let _, ok = read ~today:(today ()) ~layer:R.Site ~dir:"_research" ~voices:site_voices () in
  let _, bad =
    read ~today:(today ()) ~layer:R.Site ~dir:"_research"
      ~voices:(replace site_voices "### SV001" "### V001")
      ()
  in
  ok = []
  && List.exists (fun (d : Diagnostic.t) -> Text.contains d.message "is not SV followed") bad

let%test "a page stands on its site's research: counted together, a repeat of it named" =
  let site, _ = read ~today:(today ()) ~layer:R.Site ~dir:"_research" ~voices:site_voices () in
  let page, _ =
    read ~today:(today ()) ~layer:R.Page ~dir:"pricing/research" ~voices:good_voices
      ~competitors:good_competitors ()
  in
  let ds = stands_on { site = Some site; page } in
  let s = summary { site = Some site; page } in
  s.voices = 3 && s.peers = 1
  && List.exists
       (fun (d : Diagnostic.t) ->
         d.rule = Rule.id balance && Text.contains d.message "3 voices from 2 platforms")
       ds
  && List.exists
       (fun (d : Diagnostic.t) ->
         d.rule = Rule.id substance
         && Text.contains d.message "Same quote as SV001"
         &&
         match d.location with
         | Some l -> l.file = "pricing/research/human-voices.md"
         | None -> false)
       ds

let%test "a page without research of its own is judged at the site's files" =
  let site, _ = read ~today:(today ()) ~layer:R.Site ~dir:"_research" ~voices:site_voices () in
  let page, _ = read ~today:(today ()) ~layer:R.Page ~dir:"about/research" () in
  List.for_all
    (fun (d : Diagnostic.t) ->
      match d.location with
      | Some l ->
          d.rule <> Rule.id balance
          || l.file = "_research/human-voices.md"
          || l.file = "about/research/competitor-analysis.md"
      | None -> false)
    (stands_on { site = Some site; page })

let%test "a made-up source and a stray file in research are named" =
  let ds, _, _ =
    check
      ~voices:
        (replace good_voices "https://www.tiktok.com/@nurse/video/123"
           "https://example.com/notes/v002")
      ()
  in
  List.exists
    (fun (d : Diagnostic.t) ->
      d.rule = Rule.id substance && Text.contains d.message "reserved for examples")
    ds
  && List.length
       (strays ~dir:"research"
          [ R.voices_file; R.competitors_file; "design-notes.md"; ".DS_Store" ])
     = 1

let%fixture short_sample ?(total = 10) ~platform_count ~day_count ~dated () =
  let platform i = if i <= platform_count then "Forum" else Printf.sprintf "Other%d" i in
  let posted i =
    if i > dated then "2026-05"
    else if i <= day_count then "2026-05-01"
    else Printf.sprintf "2026-05-%02d" i
  in
  let voices =
    replace
      (voices_of ~platform ~posted total)
      "unreachable: none" "unreachable: none · shortfall: few public discussions"
  in
  let ds, summary, _ = check ~voices () in
  let dominance =
    List.filter
      (fun (d : Diagnostic.t) ->
        d.rule = Rule.id balance
        && (Text.contains d.message "come from" || Text.contains d.message "were posted on"))
      ds
  in
  ( summary.shortfalls = [ "few public discussions" ]
    && List.exists
         (fun (d : Diagnostic.t) ->
           d.rule = Rule.id balance && Text.contains d.message "half the minimums")
         ds,
    dominance )

let%test "shortfall keeps the 40% platform ceiling from the tenth voice" =
  let sample total platform_count =
    short_sample ~total ~platform_count ~day_count:3 ~dated:total ()
  in
  sample 9 5 = (true, [])
  && sample 10 4 = (true, [])
  && sample 10 5
     = ( true,
         [
           Rule.at balance
             (Filename.concat "research" R.voices_file)
             ~line:3 "5 of 10 voices (50%) come from forum."
             ~fix:
               "Keep any one platform at or below 40% so one corner of the market cannot dominate.";
         ] )

let%test "shortfall keeps the 30% day ceiling from the tenth full date, ignoring partial dates" =
  let sample dated day_count = short_sample ~platform_count:4 ~dated ~day_count () in
  sample 9 4 = (true, [])
  && sample 10 3 = (true, [])
  && sample 10 4
     = ( true,
         [
           Rule.at balance
             (Filename.concat "research" R.voices_file)
             ~line:3 "4 of 10 dated voices were posted on 2026-05-01."
             ~fix:"One thread or campaign dominates; spread across sources and time.";
         ] )

(* The skills (section 11): the process guides lfm hands to agents, as Agent Skills (agentskills.io)
   SKILL.md files embedded in the binary. [[.Name]] placeholders are filled from code constants, so
   a printed skill always matches the compiler that printed it; every printed or installed copy
   carries its version and a digest of its own text, so an install can tell an untouched copy, safe
   to replace, from one the project changed. *)
open Lfm_base
module R = Lfm_research.Research
module CC = Lfm_concept.Concept_check
module SS = Lfm_spreadsheet
module SD = Lfm_spreadsheet.Deliverable

(* The order a project uses them in; others follow by name. *)
let lifecycle = [ "research"; "design"; "implementation"; "site" ]

let rank t =
  let rec go i = function
    | [] -> List.length lifecycle
    | x :: r -> if x = t then i else go (i + 1) r
  in
  go 0 lifecycle

let topics () =
  List.map fst Embedded.skills
  |> List.sort (fun a b -> if rank a <> rank b then compare (rank a) (rank b) else compare a b)

(* ── The facts a skill quotes ── *)

let data ~version =
  [
    (".Version", version);
    (".Voices", "research/" ^ R.voices_file);
    (".Competitors", "research/" ^ R.competitors_file);
    (".SiteVoices", "_research/" ^ R.voices_file);
    (".SiteCompetitors", "_research/" ^ R.competitors_file);
    (".MinVoices", string_of_int R.min_voices);
    (".MinPlatforms", string_of_int R.min_platforms);
    (".MinPeers", string_of_int R.min_peers);
    (".Authors", String.concat " | " R.authors);
    (".Methods", String.concat " | " R.methods);
    (".PeerFacts", String.concat ", " R.peer_fields);
    (".ConceptFile", Lfm_concept.Concept.file);
    (".Design.MinVoiceNotes", string_of_int CC.min_voice_notes);
    (".Design.MinPathSteps", string_of_int CC.min_path_steps);
    (".Design.MinRejected", string_of_int CC.min_rejected);
    (".Design.MinFacts", string_of_int CC.min_facts);
    (".Design.MinAxes", string_of_int CC.min_axes);
    (".Design.MinSparks", string_of_int CC.min_sparks);
    (".Design.MaxSparks", string_of_int CC.max_sparks);
    (".Design.MinDirections", string_of_int CC.min_directions);
    (".Design.MinSpine", string_of_int CC.min_spine);
    (".Design.MinColors", string_of_int CC.min_colors);
    (".Design.MinCopy", string_of_int CC.min_copy);
    (".Printable.File", Lfm_printable.Build.file);
    (".Printable.Safe", Json.shortest_float Lfm_printable.Build.safe_mm);
    ( ".Printable.Papers",
      String.concat ", "
        (List.map (fun (p : Lfm_printable.Edition.paper) -> p.key) Lfm_printable.Edition.papers) );
    ( ".Printable.PaperText",
      Json.shortest_float (Lfm_printable.Paper_checks.min_text_pt ~digital:false) );
    ( ".Printable.TabletText",
      Json.shortest_float (Lfm_printable.Paper_checks.min_text_pt ~digital:true) );
    (".Printable.Line", Json.shortest_float Lfm_printable.Paper_checks.min_line_pt);
    (".Printable.MaxImages", string_of_int Lfm_deliver.Painted.Frame.max_images);
    (".Deliver.MinPath", string_of_int Lfm_deliver.Path.min_length);
    ( ".Deliver.Selling",
      Printf.sprintf
        {|`sell` decides where the files go, alike for every product:
- `page` (the default; a book's is `shops`): an unlisted download page at `path`, at least %d
  lowercase letters and digits (the compile's fix prints one), the checkout's success URL; no page
  may name it (`deliver.leak`). `shops`: a package for each shop, never deployed.
- `free`: a public, indexed page at a readable `path` such as `sourdough-checklist`, with a
  `description` for search, linked from the page (or it is an orphan), without `offer`. Give away
  what makes readers want the paid product; a second product of a kind sits beside the first as
  `deliverables/<kind>-<name>/` (`printable-sample`), set under that key.
- `bundle`: only in a bundle: `"bundle": {"name": "<what it is: what it holds>", "path": "…"}` in
  `deliverables` (more as `bundle-<name>`) sells every product of the page or the `units` it names
  by folder (`"/<page>/<folder>"` from another page) on its page, in shops (with
  `deliverables/bundle/listing.md`) or free, each unit's files under its name.|}
        Lfm_deliver.Path.min_length );
    (".Book.Concept", Lfm_book.Book.folder ^ "/" ^ Lfm_book.Plan.file);
    (".Book.Ledger", Lfm_book.Book.folder ^ "/" ^ Lfm_book.Ledger.file);
    (".Book.Sample", Lfm_book.Book.folder ^ "/voice.md");
    (".Book.Listing", Lfm_book.Book.folder ^ "/" ^ Lfm_deliver.Shop_listing.file);
    (".Book.Stores", String.concat ", " Lfm_book.Stores.keys);
    (".Book.Trims", String.concat " | " (List.map fst Lfm_book.Pages.trims));
    (".Book.Trim", Lfm_book.Pages.default_trim);
    (".Book.MaxRow", string_of_int Lfm_book.Plan.max_row_words);
    (".Book.MaxShare", string_of_int (int_of_float (Lfm_book.Plan.max_share *. 100.)));
    (".Book.MinWords", string_of_int Lfm_book.Plan.min_words);
    (".Book.MaxWords", string_of_int Lfm_book.Plan.max_words);
    (".Book.MaxNotice", string_of_int Lfm_book.Plan.max_notice_words);
    (".Book.MaxFrontNote", string_of_int Lfm_book.Book.max_front_note);
    (".Book.Tolerance", string_of_int (int_of_float (Lfm_book.Plan.tolerance *. 100.)));
    (".Spreadsheet.Concept", SD.folder ^ "/" ^ SS.Plan.file);
    (".Spreadsheet.Workbook", SD.folder ^ "/" ^ SD.file);
    (".Spreadsheet.Listing", SD.folder ^ "/" ^ Lfm_deliver.Shop_listing.file);
    (".Spreadsheet.Functions", String.concat ", " (List.map SS.Fn.name SS.Fn.all));
    (".Spreadsheet.Currencies", String.concat ", " SS.Locale.currencies);
    (".Spreadsheet.Types", String.concat ", " SS.Workbook.types);
    (".Spreadsheet.Styles", String.concat ", " SS.Workbook.styles);
    (".Spreadsheet.Marks", String.concat ", " SS.Workbook.marks);
    (".Spreadsheet.Charts", String.concat ", " SS.Workbook.chart_types);
    (".Spreadsheet.MaxName", string_of_int SS.Workbook.max_sheet_name);
    (".Spreadsheet.MaxRows", Numbers.count SS.Workbook.max_rows);
    (".Spreadsheet.MaxFormula", Numbers.count SS.Parse.max_length);
    (".Spreadsheet.Tolerance", Json.shortest_float SS.Fill.tolerance);
    (".Spreadsheet.Wording", String.concat ", " SS.Wording.languages);
    (".Spreadsheet.MaxImages", string_of_int Lfm_deliver.Painted.Frame.max_images);
    (".Spreadsheet.Example", SS.Workbook.example);
    (".Spreadsheet.Empty", SS.Workbook.empty);
    (".Document.Dir", Lfm_document.Deliverable.folder);
    (".Document.Concept", Lfm_document.Deliverable.folder ^ "/" ^ Lfm_document.Plan.file);
    (".Document.Fonts", Lfm_document.Deliverable.folder ^ "/" ^ Lfm_office.Fonts.folder);
    (".Document.Listing", Lfm_document.Deliverable.folder ^ "/" ^ Lfm_deliver.Shop_listing.file);
    ( ".Document.Papers",
      String.concat ", " (List.map (fun (p : Lfm_office.Paper.t) -> p.key) Lfm_office.Paper.all) );
    (".Deck.Dir", Lfm_deck.Deliverable.folder);
    (".Deck.Concept", Lfm_deck.Deliverable.folder ^ "/concept.md");
    (".Deck.Fonts", Lfm_deck.Deliverable.folder ^ "/" ^ Lfm_office.Fonts.folder);
    (".Deck.Listing", Lfm_deck.Deliverable.folder ^ "/" ^ Lfm_deliver.Shop_listing.file);
    (".Paper.Dir", Lfm_paper.Deliverable.folder);
    (".Paper.Concept", Lfm_paper.Deliverable.folder ^ "/" ^ Lfm_paper.Plan.file);
    (".Paper.Fonts", Lfm_paper.Deliverable.folder ^ "/" ^ Lfm_office.Fonts.folder);
    (".Paper.Styles", String.concat " | " Lfm_paper.Deliverable.styles);
    (".Paper.Kinds", String.concat " | " (List.map fst Lfm_paper.Plan.kinds));
    ( ".Paper.MinWords",
      String.concat ", "
        (List.map
           (fun (n, k) -> Printf.sprintf "%s %s" n (Numbers.count (Lfm_paper.Plan.min_words k)))
           Lfm_paper.Plan.kinds) );
    ( ".Paper.MinRefs",
      String.concat ", "
        (List.map
           (fun (n, k) -> Printf.sprintf "%s %d" n (Lfm_paper.Plan.min_references k))
           Lfm_paper.Plan.kinds) );
    (".Paper.Tolerance", string_of_int (int_of_float (Lfm_paper.Plan.tolerance *. 100.)));
    (".Shops.EtsyFiles", string_of_int Lfm_deliver.Shops.etsy_files);
    (".Listing.File", Lfm_deliver.Shop_listing.file);
    (".Listing.MaxTitle", string_of_int Lfm_deliver.Shop_listing.max_title);
    (".Listing.MinDescription", string_of_int Lfm_deliver.Shop_listing.min_description);
    (".Listing.MaxBackCover", string_of_int Lfm_deliver.Shop_listing.max_back_cover);
    (".Listing.MaxTags", string_of_int Lfm_deliver.Shop_listing.max_tags);
    (".Listing.MaxTag", string_of_int Lfm_deliver.Shop_listing.max_tag);
  ]

(* Every [[key]] replaced by its value; an unknown key is an error, as a typo must never ship. *)
let fill ~data text =
  let b = Buffer.create (String.length text) in
  let rec go i =
    match Text.find ~from:i text "[[" with
    | None ->
        Buffer.add_string b (String.sub text i (String.length text - i));
        Ok (Buffer.contents b)
    | Some a -> (
        Buffer.add_string b (String.sub text i (a - i));
        match Text.find ~from:a text "]]" with
        | None -> Error "an unclosed [["
        | Some e -> (
            let key = String.trim (String.sub text (a + 2) (e - a - 2)) in
            match List.assoc_opt key data with
            | Some v ->
                Buffer.add_string b v;
                go (e + 2)
            | None -> Error ("no value for [[" ^ key ^ "]]")))
  in
  go 0

(* ── Frontmatter and stamp ── *)

let frontmatter text =
  match Text.drop_prefix ~prefix:"---\n" text with
  | None -> Error "missing --- frontmatter"
  | Some rest -> (
      match Text.find rest "\n---\n" with
      | None -> Error "missing --- frontmatter"
      | Some e -> (
          let field k =
            List.find_map
              (fun l -> Text.drop_prefix ~prefix:(k ^ ": ") l)
              (String.split_on_char '\n' (String.sub rest 0 e))
          in
          match (field "name", field "description") with
          | Some n, Some d when n <> "" && d <> "" -> Ok (n, d)
          | _ -> Error "frontmatter needs name and description"))

let version_key = "lfm-version"
let digest_key = "lfm-sha256"
let digest s = Digestif.SHA256.(to_hex (digest_string s))

(* The metadata block added to the frontmatter: the version, and the digest of the text with an
   empty digest. *)
let stamp text ~version =
  let rest = Option.value (Text.drop_prefix ~prefix:"---\n" text) ~default:text in
  let e = Option.value (Text.find rest "\n---\n") ~default:0 in
  let head = String.sub rest 0 e and body = String.sub rest (e + 5) (String.length rest - e - 5) in
  let unsigned =
    Printf.sprintf "---\n%s\nmetadata:\n  %s: %S\n  %s: \"\"\n---\n%s" head version_key version
      digest_key body
  in
  Text.replace_all unsigned ~sub:(digest_key ^ ": \"\"")
    ~by:(digest_key ^ ": \"" ^ digest unsigned ^ "\"")

type skill = { topic : string; name : string; description : string; text : string }

let render ~version topic =
  match List.assoc_opt topic Embedded.skills with
  | None -> Error ("no skill " ^ topic)
  | Some source -> (
      match fill ~data:(data ~version) source with
      | Error e -> Error ("skill " ^ topic ^ ": " ^ e)
      | Ok text -> (
          match frontmatter text with
          | Error e -> Error ("skill " ^ topic ^ ": " ^ e)
          | Ok (name, description) -> Ok { topic; name; description; text = stamp text ~version }))

(* Every skill, in lifecycle order, rendered once per version. A skill that does not render is a bug
   the tests catch. *)
let rendered = Hashtbl.create 2
let rendered_lock = Mutex.create ()

let all ~version =
  Mutex.protect rendered_lock (fun () ->
      match Hashtbl.find_opt rendered version with
      | Some l -> l
      | None ->
          let l = List.filter_map (fun t -> Result.to_option (render ~version t)) (topics ()) in
          Hashtbl.replace rendered version l;
          l)

let get ~version topic =
  if String.exists (fun c -> c = '/' || c = '.') topic || not (List.mem_assoc topic Embedded.skills)
  then None
  else Result.to_option (render ~version topic)

let root = Embedded.root

(* ── Copies on disk ── *)

let agents_dir = ".agents/skills"
let claude_dir = ".claude/skills"

type state = Current | Outdated | Modified | Foreign
type copy = { name : string; path : string; version : string; state : state }

let state_name = function
  | Current -> "current"
  | Outdated -> "outdated"
  | Modified -> "modified"
  | Foreign -> "foreign"

(* The value of a metadata line ("  lfm-version: \"0.3.0\""), and the line. *)
let meta text key =
  List.find_map
    (fun l ->
      match Text.drop_prefix ~prefix:("  " ^ key ^ ": \"") l with
      | Some v when String.ends_with ~suffix:"\"" v -> Some (String.sub v 0 (String.length v - 1), l)
      | _ -> None)
    (String.split_on_char '\n' text)

(* How a copy relates to this binary's rendering [want] ("" for a skill it no longer has). *)
let inspect text ~want =
  let version = match meta text version_key with Some (v, _) -> v | None -> "" in
  match meta text digest_key with
  | None -> (version, Foreign)
  | Some _ when text = want -> (version, Current)
  | Some (d, line) ->
      let unsigned = Text.replace_all text ~sub:line ~by:("  " ^ digest_key ^ ": \"\"") in
      if digest unsigned <> d then (version, Modified) else (version, Outdated)

(* The lfm-* skills in one skills folder. An unreadable copy is an error, never a missing one: an
   install would otherwise replace it. *)
let scan ~version dir =
  let current = List.map (fun (s : skill) -> (s.name, s.text)) (all ~version) in
  match Sys.readdir dir with
  | exception Sys_error _ -> Ok []
  | names ->
      List.fold_left
        (fun acc n ->
          Result.bind acc (fun copies ->
              if not (String.starts_with ~prefix:"lfm-" n) then Ok copies
              else
                let file = Filename.concat (Filename.concat dir n) "SKILL.md" in
                match Unix.stat file with
                | exception Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> Ok copies
                | exception Unix.Unix_error (e, _, _) -> Error (file ^ ": " ^ Unix.error_message e)
                | _ -> (
                    match In_channel.with_open_bin file In_channel.input_all with
                    | exception Sys_error m -> Error m
                    | text ->
                        let version, state =
                          inspect text ~want:(Option.value ~default:"" (List.assoc_opt n current))
                        in
                        Ok (copies @ [ { name = n; path = file; version; state } ]))))
        (Ok [])
        (List.sort compare (Array.to_list names))

(* The lfm skills an agent working in [dir] may load: the skill folders of [dir] and every folder
   above it, the home folder included. A folder reached twice through links counts once. *)
let find ~version dir =
  let seen = Hashtbl.create 8 in
  let rec up d acc =
    let acc =
      List.fold_left
        (fun acc rel ->
          let folder = Filename.concat d rel in
          match Unix.realpath folder with
          | exception Unix.Unix_error _ -> acc
          | real when Hashtbl.mem seen real -> acc
          | real -> (
              Hashtbl.replace seen real ();
              match scan ~version folder with Ok c -> acc @ c | Error _ -> acc))
        acc [ agents_dir; claude_dir ]
    in
    let p = Filename.dirname d in
    if p = d then acc else up p acc
  in
  up (Fs.absolute dir) []

(* One note per folder holding copies an older lfm wrote, with the command that updates them. *)
let outdated_notes ?(show = Fun.id) copies =
  List.filter_map
    (fun (c : copy) ->
      if c.state = Outdated then Some (Filename.dirname (Filename.dirname c.path)) else None)
    copies
  |> List.sort_uniq compare
  |> List.map (fun folder ->
      ( folder,
        Printf.sprintf "lfm skills in %s are outdated; lfm skills install %s updates them"
          (show folder)
          (show (Filename.dirname (Filename.dirname folder))) ))

type action = Created | Unchanged | Updated | Replaced | Kept | Removed

let action_name = function
  | Created -> "created"
  | Unchanged -> "unchanged"
  | Updated -> "updated"
  | Replaced -> "replaced"
  | Kept -> "kept"
  | Removed -> "removed"

type change = { cname : string; cpath : string; action : action; reason : string }

(* Replaces [file] atomically, creating its folders. *)
let write file text =
  Fs.mkdir_p (Filename.dirname file);
  let tmp = Filename.temp_file ~temp_dir:(Filename.dirname file) ".SKILL.md." "" in
  match
    Out_channel.with_open_bin tmp (fun oc -> output_string oc text);
    Unix.chmod tmp 0o644;
    Sys.rename tmp file
  with
  | () -> ()
  | exception e ->
      (try Sys.remove tmp with Sys_error _ -> ());
      raise e

let describe = function Foreign -> "not written by lfm" | _ -> "changed in this project"

(* Every skill into [dir] (a skills folder), each as <name>/SKILL.md. Copies the project changed, and
   SKILL.md files lfm did not write, are kept unless [force]. Untouched copies of skills this binary
   no longer has are removed. Other files in a skill folder are never touched. *)
(* Skills for a one-time job are printed when it comes up, never installed: in a project they would
   outlive it. *)
let print_only = [ "migrate" ]

let installed ~version =
  List.filter (fun (s : skill) -> not (List.mem s.topic print_only)) (all ~version)

let install ~version ~force dir =
  Result.bind (scan ~version dir) (fun existing ->
      try
        let changes =
          List.map
            (fun (s : skill) ->
              let file = Filename.concat (Filename.concat dir s.name) "SKILL.md" in
              let action, reason =
                match List.find_opt (fun (c : copy) -> c.name = s.name) existing with
                | None -> (Created, "")
                | Some { state = Current; _ } -> (Unchanged, "")
                | Some ({ state = Outdated; _ } as c) ->
                    (Updated, if c.version <> version then "was lfm " ^ c.version else "")
                | Some c when force -> (Replaced, describe c.state)
                | Some c -> (Kept, describe c.state ^ "; --force replaces it")
              in
              (match action with
              | Created | Updated | Replaced -> write file s.text
              | Unchanged | Kept | Removed -> ());
              { cname = s.name; cpath = file; action; reason })
            (installed ~version)
        in
        let names = List.map (fun (s : skill) -> s.name) (installed ~version) in
        let removed =
          List.filter_map
            (fun (c : copy) ->
              if List.mem c.name names || c.state <> Outdated then None
              else (
                Sys.remove c.path;
                (try Unix.rmdir (Filename.dirname c.path) with Unix.Unix_error _ -> ());
                Some
                  {
                    cname = c.name;
                    cpath = c.path;
                    action = Removed;
                    reason = "no longer part of lfm";
                  }))
            existing
        in
        Ok (changes @ removed)
      with
      | Sys_error m | Failure m -> Error m
      | Unix.Unix_error (e, _, p) -> Error (p ^ ": " ^ Unix.error_message e))

(* ── Where an install writes ── *)

type folder = { rel : string; readers : string; why : string }

let readers rel =
  if rel = agents_dir then "Codex, Cursor, OpenCode, Gemini CLI and GitHub Copilot"
  else "Claude Code"

(* The folders [lfm skills install] writes to: as asked; else those that already hold lfm skills;
   else .claude/skills when Claude Code runs this or the project has only a .claude folder; else
   .agents/skills, the shared default. *)
let choose ~version ~agents ~claude ~claude_code base =
  let f rel why = { rel; readers = readers rel; why } in
  let asked =
    (if agents then [ f agents_dir "as asked" ] else [])
    @ if claude then [ f claude_dir "as asked" ] else []
  in
  if asked <> [] then asked
  else
    let holding =
      List.filter_map
        (fun rel ->
          match scan ~version (Filename.concat base rel) with
          | Ok (_ :: _) -> Some (f rel "where lfm skills already were")
          | _ -> None)
        [ agents_dir; claude_dir ]
    in
    if holding <> [] then holding
    else if claude_code then [ f claude_dir "since Claude Code runs this" ]
    else if
      Sys.file_exists (Filename.concat base ".claude")
      && not (Sys.file_exists (Filename.concat base ".agents"))
    then [ f claude_dir "since the project has a .claude folder" ]
    else [ f agents_dir "the shared default" ]

(* ── Tests ── *)

let%fixture v = "1.2.3"
let%fixture skills_of () = all ~version:v

let%fixture frontmatter_values text =
  match Text.find text "\n---\n" with
  | Some e -> String.split_on_char '\n' (String.sub text 4 (e - 4))
  | None -> []

let%fixture body text =
  match Text.find ~from:4 text "\n---\n" with
  | Some e -> String.sub text (e + 5) (String.length text - e - 5)
  | None -> text

let%test "every skill follows the Agent Skills spec and lfm's own rules" =
  let ss = skills_of () in
  List.length ss = List.length (topics ())
  && List.for_all
       (fun (s : skill) ->
         let name_ok =
           s.name = "lfm-" ^ s.topic
           && String.length s.name <= 64
           && String.for_all (fun c -> (c >= 'a' && c <= 'z') || c = '-') s.name
         in
         let dl = Utf8.length s.description in
         let desc_ok =
           dl >= 200 && dl <= 1024
           && Text.contains s.description "Use "
           && Text.contains s.description "Not for"
         in
         (* YAML stays trivial: no value holds ": ", "<" or ">". *)
         let values_ok =
           List.for_all
             (fun l ->
               match Text.find l ": " with
               | Some i when not (String.starts_with ~prefix:" " l) ->
                   let value = String.sub l (i + 2) (String.length l - i - 2) in
                   not
                     (Text.contains value ": " || String.contains value '<'
                    || String.contains value '>')
               | _ -> true)
             (frontmatter_values s.text)
         in
         let b = body s.text in
         let lines = List.length (String.split_on_char '\n' b) in
         let banned =
           [ "[["; "]]"; "\xe2\x80\x94"; "TODO"; "MUST"; "NEVER"; "mcp__"; "WebSearch"; "WebFetch" ]
         in
         let ok =
           name_ok && desc_ok && values_ok && lines <= 250
           && String.length b / 4 <= 5000
           && List.for_all (fun w -> not (Text.contains s.text w)) banned
           && Text.contains s.text "metadata:\n  lfm-version: \"1.2.3\"\n  lfm-sha256: \""
         in
         if not ok then
           prerr_endline
             (Printf.sprintf "skill %s: name %b desc %b (%d) values %b lines %d tokens %d banned %s"
                s.topic name_ok desc_ok dl values_ok lines
                (String.length b / 4)
                (String.concat "," (List.filter (Text.contains s.text) banned)));
         ok)
       ss

let%test "a topic is a skill's name, nothing else" =
  (match get ~version:v "research" with
    | Some (s : skill) -> s.name = "lfm-research" && Text.contains s.text "research/human-voices.md"
    | None -> false)
  && List.for_all
       (fun t -> get ~version:v t = None)
       [ "nope"; "../research"; "research/SKILL.md"; "" ]

let%test "an unknown placeholder never ships" =
  fill ~data:(data ~version:v) "a [[.Nope]] b" = Error "no value for [[.Nope]]"
  && fill ~data:(data ~version:v) "a [[.MinVoices]] b" = Ok "a 60 b"

let%test "the research skill carries its non-negotiables early, and the real minimums" =
  match get ~version:v "research" with
  | None -> false
  | Some (s : skill) ->
      let first =
        String.concat "\n" (List.filteri (fun i _ -> i < 44) (String.split_on_char '\n' s.text))
      in
      List.for_all (Text.contains first)
        [ "Verbatim or nothing"; "Never write from memory"; "Read before write" ]
      && List.for_all (Text.contains s.text)
           [ "60 voices"; "5 platforms"; "12 peers"; "research/competitor-analysis.md"; "SV001" ]

(* The text between <example> and </example>, each. *)
let%fixture examples text =
  let rec go i acc =
    match Text.find ~from:i text "<example>\n" with
    | None -> List.rev acc
    | Some a -> (
        match Text.find ~from:a text "</example>" with
        | Some e -> go (e + 1) (String.sub text (a + 10) (e - a - 10) :: acc)
        | None -> List.rev acc)
  in
  go 0 []

let%test "the research skill's examples parse with the real parser" =
  match get ~version:v "research" with
  | None -> false
  | Some (s : skill) ->
      let ex = examples s.text in
      let batch =
        "## Batch 2026-10-17 \xc2\xb7 from zero \xc2\xb7 queries: \"q\" \xc2\xb7 unreachable: none\n\n"
      in
      List.length ex >= 3
      && List.for_all
           (fun e ->
             if String.starts_with ~prefix:"### V" e then
               snd (R.parse_voices ("# Human voices: X\n\n" ^ batch ^ e)) = []
             else if String.starts_with ~prefix:"### P" e then
               let _, ps =
                 R.parse_competitors
                   ("# Competitor analysis: X\n\n## Batch 2026-10-17 \xc2\xb7 from zero\n\n" ^ e)
               in
               ps = []
             else if String.starts_with ~prefix:"## Batch" e then
               snd (R.parse_voices ("# Human voices: X\n\n" ^ e)) = []
             else false)
           ex

let%test
    "the design skill's concept template parses with the real parser, and quotes the real minimums"
    =
  match get ~version:v "design" with
  | None -> false
  | Some (s : skill) -> (
      match Text.find s.text "```markdown\n# Concept:" with
      | None -> false
      | Some a ->
          let start = a + 12 in
          let e = Option.get (Text.find ~from:start s.text "\n```") in
          let template = String.sub s.text start (e - start + 1) in
          let _, problems, last = Lfm_concept.Concept.parse ~file:"concept.md" template in
          let doc, _, _ = Lfm_concept.Concept.parse ~file:"concept.md" template in
          problems = []
          && Lfm_concept.Concept.missing doc ~last_line:last = []
          && List.for_all (Text.contains s.text)
               [
                 "least 8 observations";
                 "At least 10 checked facts";
                 "3 to 5 details";
                 "at least 8 directions";
               ])

let%test
    "the book skill's concept template parses with the book's parser: every section, no format \
     problem" =
  match get ~version:v "book" with
  | None -> false
  | Some (s : skill) -> (
      match Text.find s.text "```markdown\n# Book:" with
      | None -> false
      | Some a ->
          let start = a + 12 in
          let e = Option.get (Text.find ~from:start s.text "\n```") in
          let template = String.sub s.text start (e - start + 1) in
          let _, ds = Lfm_book.Plan.parse ~file:"concept.md" template in
          (* The template's placeholders are not values; only the format must hold. *)
          not
            (List.exists
               (fun (d : Diagnostic.t) ->
                 Text.contains d.message "Missing section" || Text.contains d.message "is not | ")
               ds))

(* The text of the first fenced block that starts with [lead], its fence line dropped. *)
let%fixture fenced text ~fence ~lead =
  match Text.find text ("```" ^ fence ^ "\n" ^ lead) with
  | None -> None
  | Some a ->
      let start = a + 4 + String.length fence in
      Option.map
        (fun e -> String.sub text start (e - start + 1))
        (Text.find ~from:start text "\n```")

let%test "the spreadsheet skill's concept template reads with the spreadsheet's parser" =
  match get ~version:v "spreadsheet" with
  | None -> false
  | Some (s : skill) -> (
      match fenced s.text ~fence:"markdown" ~lead:"# Spreadsheet:" with
      | None -> false
      | Some template ->
          (* The accent is a slot; any colour fills it. *)
          let filled = Text.replace_all template ~sub:"#rrggbb" ~by:"#2f5d50" in
          let plan, problems = SS.Plan.read filled in
          List.iter (fun (_, m, _) -> prerr_endline m) problems;
          problems = [] && plan.accent = "#2f5d50" && List.length plan.tabs = 1)

let%test
    "the spreadsheet skill's workbook builds: valid, laid out, computed without error, every \
     expected value met in both editions" =
  match get ~version:v "spreadsheet" with
  | None -> false
  | Some (s : skill) -> (
      match fenced s.text ~fence:"json" ~lead:"{\"editions\"" with
      | None -> false
      | Some json -> (
          match SS.Workbook.read json with
          | Error (ps, _) ->
              List.iter (fun (p : SS.Workbook.problem) -> prerr_endline p.message) ps;
              false
          | Ok (w, _) ->
              let problems =
                SS.Workbook.validate w
                @ List.concat_map
                    (fun e ->
                      let ed, laid = SS.Layout.make ~now:46000 w e in
                      laid
                      @ List.concat_map
                          (fun d ->
                            let f, filled = SS.Fill.fill ed w d in
                            filled
                            @ SS.Fill.compute f
                                (Option.value ~default:[] (List.assoc_opt d w.expect)))
                          [ SS.Workbook.empty; SS.Workbook.example ])
                    w.editions
              in
              List.iter
                (fun (p : SS.Workbook.problem) -> prerr_endline (p.path ^ ": " ^ p.message))
                problems;
              problems = []
              && List.length w.editions = 2
              && List.mem_assoc SS.Workbook.example w.expect
              && List.length
                   (List.sort_uniq compare
                      (List.map (fun (x : SS.Workbook.sheet) -> x.kind) w.sheets))
                 = 4))

(* The backticked words of the bullet that opens with [lead], up to the next bullet or heading. *)
let%fixture keys_of text ~lead =
  match Text.find text ("\n- " ^ lead) with
  | None -> []
  | Some a ->
      let e =
        List.fold_left
          (fun m sub -> match Text.find ~from:(a + 3) text sub with Some i -> min m i | None -> m)
          (String.length text) [ "\n- "; "\n#"; "\n\n" ]
      in
      let part = String.sub text a (e - a) in
      String.split_on_char '`' part
      |> List.filteri (fun i _ -> i mod 2 = 1)
      |> List.filter (fun w -> w <> "" && String.for_all (fun c -> c >= 'a' && c <= 'z') w)

(* The trial of 2026-12-13 wrote "style": "input" on table columns, as the skill said inputs carry
   the input style, and workbook.json refused it. *)
let%test "every key the spreadsheet skill documents is one workbook.json reads where it says" =
  match get ~version:v "spreadsheet" with
  | None -> false
  | Some (s : skill) -> (
      let check lead known =
        let ks = keys_of s.text ~lead in
        List.iter (fun k -> if not (List.mem k known) then prerr_endline (lead ^ " names " ^ k)) ks;
        List.length ks >= 4 && List.for_all (fun k -> List.mem k known) ks
      in
      let kinds = [ "guide"; "form"; "table"; "report" ] in
      check "**Cells**" SS.Workbook.cell_fields
      && check "**Columns**" SS.Workbook.column_fields
      && check "**Sheets**" (SS.Workbook.sheet_fields @ kinds @ SS.Workbook.cell_fields)
      && (not (List.mem "style" SS.Workbook.column_fields))
      &&
      (* The example's every key, at every depth, is read. *)
      match fenced s.text ~fence:"json" ~lead:"{\"editions\"" with
      | None -> false
      | Some json -> Result.is_ok (SS.Workbook.read json))

let%test "a column given a style is told the style follows from its formula" =
  match
    SS.Workbook.read
      {|{"editions": [{"key": "en", "language": "en", "currency": "USD"}], "sheets": [{"key": "t", "name": "T", "kind": "table", "rows": 5, "columns": [{"key": "a", "title": "A", "type": "money", "style": "input"}]}]}|}
  with
  | Error (ps, _) ->
      List.exists
        (fun (p : SS.Workbook.problem) ->
          p.path = "sheets[0].columns[0].style"
          && Text.contains p.fix "without a formula is an input")
        ps
  | Ok _ -> false

let%test "every rule the spreadsheet skill names exists, and every sheet kind it builds" =
  ignore SS.Spreadsheet_rules.config;
  ignore Lfm_concept.Concept_rule.open_;
  match get ~version:v "spreadsheet" with
  | None -> false
  | Some (s : skill) ->
      let t = s.text in
      let rec ids i acc =
        match
          List.filter_map
            (fun p -> Option.map (fun k -> (k, p)) (Text.find ~from:i t p))
            [ "`spreadsheet."; "`concept." ]
          |> List.sort compare
        with
        | [] -> acc
        | (k, p) :: _ ->
            let st = k + 1 in
            let e = ref (st + String.length p - 1) in
            while
              !e < String.length t
              && (t.[!e] = '.' || t.[!e] = '-' || (t.[!e] >= 'a' && t.[!e] <= 'z'))
            do
              incr e
            done;
            ids !e (String.sub t st (!e - st) :: acc)
      in
      let named = List.sort_uniq compare (ids 0 []) in
      let missing =
        List.filter
          (fun id -> match Rule_id.of_string id with Ok r -> Rule.find r = None | Error _ -> true)
          named
      in
      List.iter (fun m -> prerr_endline ("no rule " ^ m)) missing;
      List.length named >= 7
      && missing = []
      && List.for_all
           (fun k -> Text.contains t ("`" ^ k ^ "`"))
           [ "guide"; "form"; "table"; "report" ]
      && List.for_all (fun f -> Text.contains t f) [ "XLOOKUP"; "INDEX"; "MATCH"; "SUMPRODUCT" ]

(* ── Copies and installs ── *)

let%fixture in_dir f = Lfm_testkit.with_temp_dir "lfm-skills" f

let%test "a stamp tells current, outdated, modified and foreign copies apart" =
  let (s : skill) = List.hd (skills_of ()) in
  let older = Option.get (get ~version:"1.0.0" s.topic) in
  inspect s.text ~want:s.text = ("1.2.3", Current)
  && inspect older.text ~want:s.text = ("1.0.0", Outdated)
  && snd (inspect (older.text ^ "edit") ~want:s.text) = Modified
  && snd (inspect "---\nname: lfm-research\n---\n" ~want:s.text) = Foreign

let%fixture actions r =
  match r with
  | Ok cs -> List.map (fun (c : change) -> (action_name c.action, c.cname, c.reason)) cs
  | Error _ -> []

let%test "install updates untouched copies only, removes dropped ones, and keeps other files" =
  in_dir @@ fun d ->
  let dir = Filename.concat d agents_dir in
  let names = List.map (fun (s : skill) -> s.name) (installed ~version:v) in
  let first = actions (install ~version:"1.0.0" ~force:false dir) in
  let again = actions (install ~version:"1.0.0" ~force:false dir) in
  (* The project edits one copy, replaces another, adds a file, and an old lfm left a skill behind. *)
  let file n = Filename.concat (Filename.concat dir n) "SKILL.md" in
  let edited = List.nth names 0 and foreign = List.nth names 1 in
  Fs.write_atomic (file edited) (Option.get (Fs.read (file edited)) ^ "mine\n");
  Fs.write_atomic (file foreign) "---\nname: mine\n---\n";
  Fs.write_atomic (Filename.concat (Filename.concat dir (List.nth names 2)) "notes.md") "keep";
  Fs.write_atomic (file "lfm-gone")
    (stamp "---\nname: lfm-gone\ndescription: gone\n---\nx" ~version:"1.0.0");
  let update = actions (install ~version:v ~force:false dir) in
  let forced = actions (install ~version:v ~force:true dir) in
  first = List.map (fun n -> ("created", n, "")) names
  && again = List.map (fun n -> ("unchanged", n, "")) names
  && List.mem ("kept", edited, "changed in this project; --force replaces it") update
  && List.mem ("kept", foreign, "not written by lfm; --force replaces it") update
  && List.mem ("updated", List.nth names 2, "was lfm 1.0.0") update
  && List.mem ("removed", "lfm-gone", "no longer part of lfm") update
  && List.mem ("replaced", edited, "changed in this project") forced
  && List.mem ("replaced", foreign, "not written by lfm") forced
  && Fs.read (Filename.concat (Filename.concat dir (List.nth names 2)) "notes.md") = Some "keep"
  && (not (Sys.file_exists (Filename.concat dir "lfm-gone")))
  && Array.for_all
       (fun n -> not (String.starts_with ~prefix:".SKILL.md" n))
       (Sys.readdir (Filename.concat dir edited))

let%test "an unreadable copy fails the install and stays as it is" =
  in_dir @@ fun d ->
  let dir = Filename.concat d agents_dir in
  ignore (install ~version:v ~force:false dir);
  let f = Filename.concat (Filename.concat dir "lfm-research") "SKILL.md" in
  Unix.chmod f 0;
  let r = install ~version:"2.0.0" ~force:true dir in
  Unix.chmod f 0o644;
  Result.is_error r
  && Fs.read f = Option.map (fun (s : skill) -> s.text) (get ~version:v "research")

let%test "one note per folder of outdated copies, naming the install that updates them" =
  in_dir @@ fun d ->
  ignore (install ~version:"1.0.0" ~force:false (Filename.concat d claude_dir));
  ignore (install ~version:v ~force:false (Filename.concat d agents_dir));
  let d = Fs.absolute d in
  outdated_notes (find ~version:v d)
  = [
      ( Filename.concat d claude_dir,
        Printf.sprintf "lfm skills in %s/%s are outdated; lfm skills install %s updates them" d
          claude_dir d );
    ]

let%test "find walks up and counts a linked folder once" =
  in_dir @@ fun d ->
  let project = Filename.concat d "a/b" in
  Fs.mkdir_p project;
  ignore (install ~version:"1.0.0" ~force:false (Filename.concat d claude_dir));
  Unix.symlink (Filename.concat d ".claude") (Filename.concat d "a/.claude");
  let found = find ~version:v project in
  List.length found = List.length (installed ~version:v)
  && List.for_all (fun (c : copy) -> c.state = Outdated && c.version = "1.0.0") found

let%test
    "install chooses as asked, then where skills are, then the running agent, then the shared \
     default" =
  in_dir @@ fun d ->
  let rels l = List.map (fun (f : folder) -> f.rel) l in
  let pick ?(agents = false) ?(claude = false) ?(claude_code = false) () =
    rels (choose ~version:v ~agents ~claude ~claude_code d)
  in
  let default = pick () in
  let running = pick ~claude_code:true () in
  Fs.mkdir_p (Filename.concat d ".claude");
  let claude_only = pick () in
  ignore (install ~version:v ~force:false (Filename.concat d agents_dir));
  let existing = pick ~claude_code:true () in
  default = [ agents_dir ] && running = [ claude_dir ] && claude_only = [ claude_dir ]
  && existing = [ agents_dir ]
  && pick ~agents:true ~claude:true () = [ agents_dir; claude_dir ]

let%test "a one-time skill prints but is never installed" =
  get ~version:v "migrate" <> None
  && not (List.exists (fun (s : skill) -> s.topic = "migrate") (installed ~version:v))

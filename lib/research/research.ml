(* The research files (section 12), read exactly as the lfm-research skill writes them. Structure
   lives only in lines that start with a heading marker, a field marker or a table pipe. Quotes are
   blockquotes: every line starts with ">", so verbatim text may contain anything, "#", "·" and
   URLs included. A parse never stops at a problem, so every defect of a file is reported at once. *)
open Lfm_base

let voices_file = "human-voices.md"
let competitors_file = "competitor-analysis.md"
let min_voices = 60
let min_platforms = 5
let min_peers = 12
let authors = [ "buyer"; "adjacent"; "creator"; "brand"; "expert" ]
let methods = [ "connector"; "fetch"; "browser"; "user" ]

let peer_fields =
  [
    "Opening";
    "Palette";
    "Type";
    "Imagery";
    "Motion";
    "Mechanism";
    "Proof";
    "Price";
    "Tone";
    "Takeaway";
  ]

let sep = " \xc2\xb7 "

type layer = Page | Site

let voice_prefix = function Page -> "V" | Site -> "SV"
let peer_prefix = function Page -> "P" | Site -> "SP"

module Id = struct
  type t = { layer : layer; kind : [ `Voice | `Peer ]; n : int }

  let prefix layer = function `Voice -> voice_prefix layer | `Peer -> peer_prefix layer
  let digit c = c >= '0' && c <= '9'

  (* "V012", "SP003": the prefix, then three to six digits, above zero. *)
  let of_string s =
    let len = String.length s in
    let layer, k = if len > 0 && s.[0] = 'S' then (Site, 1) else (Page, 0) in
    let kind =
      if k >= len then None
      else match s.[k] with 'V' -> Some `Voice | 'P' -> Some `Peer | _ -> None
    in
    let d = len - k - 1 in
    match kind with
    | Some kind when d >= 3 && d <= 6 && String.for_all digit (String.sub s (k + 1) d) ->
        let n = int_of_string (String.sub s (k + 1) d) in
        if n > 0 then Some { layer; kind; n } else None
    | _ -> None

  let make layer kind n = if n < 1 then invalid_arg "Research.Id.make" else { layer; kind; n }
  let to_string t = Printf.sprintf "%s%03d" (prefix t.layer t.kind) t.n
end

type problem = Md.problem = { line : int; message : string; hint : string }
type mode = From_zero | Ongoing of string

type batch = {
  line : int;
  date : Day.t;
  mode : mode;
  queries : string;
  unreachable : string;
  shortfall : string;
}

type import = { date : Day.t; origin : string }

type voice = {
  line : int;
  id : Id.t;
  platform : string;
  place : string;
  author : string;
  posted : (Day.t * [ `Year | `Month | `Day ]) option;
  fetched : Day.t option;
  via : string;
  quote : string;
  url : string;
  observer : string;
  imported : import option;
  batch : Day.t option;
}

type voices = { title : string; batches : batch list; entries : voice list }

type peer = {
  line : int;
  id : Id.t;
  name : string;
  url : string;
  fetched : Day.t option;
  via : string;
  facts : (string * string) list;
  imported : import option;
  batch : Day.t option;
}

type grid_row = { line : int; column : string; value : string; peers : int }

type competitors = {
  title : string;
  batches : batch list;
  entries : peer list;
  grid : grid_row list;
  grid_line : int;
  baseline : string;
  gaps : string list;
}

(* ── Small readers ── *)

(* Text split at every separator, like Go's strings.Split. *)
let split s = Text.replace_all s ~sub:sep ~by:"\000" |> String.split_on_char '\000'

(* [cut s sub]: before and after the first [sub]. *)
let cut s sub =
  Option.map
    (fun i ->
      ( String.sub s 0 i,
        String.sub s (i + String.length sub) (String.length s - i - String.length sub) ))
    (Text.find s sub)

let prefixed ~prefix s = Text.drop_prefix ~prefix s
let trim = String.trim
let preview = Md.preview
let quote = Md.quote

(* An absolute http(s) URL with a host, without spaces or angle brackets. *)
let web_url s =
  let host rest =
    let n = String.length rest in
    let rec stop i = if i < n && not (String.contains "/?#" rest.[i]) then stop (i + 1) else i in
    stop 0 > 0
  in
  (not (String.exists (fun c -> c = ' ' || c = '<' || c = '>' || Char.code c < 32) s))
  &&
  match (prefixed ~prefix:"https://" s, prefixed ~prefix:"http://" s) with
  | Some r, _ | None, Some r -> host r
  | None, None -> false

let posted_date s =
  match String.length s with
  | 10 -> Option.map (fun d -> (d, `Day)) (Day.parse s)
  | 7 when s.[4] = '-' -> Option.map (fun d -> (d, `Month)) (Day.parse (s ^ "-01"))
  | 4 when String.for_all (fun c -> c >= '0' && c <= '9') s ->
      Option.map (fun d -> (d, `Year)) (Day.parse (s ^ "-01-01"))
  | _ -> None

(* An entry's ID, of its file's layer and kind. *)
let entry_id field layer kind =
  match Id.of_string field with
  | Some (id : Id.t) when id.layer = layer && id.kind = kind -> Some id
  | _ -> None

let entry_count s =
  if s = "" || String.length s > 7 || not (String.for_all (fun c -> c >= '0' && c <= '9') s) then
    None
  else Some (int_of_string s)

let platform field =
  let field = trim field in
  match Text.find field " (" with
  | Some i when i > 0 && String.ends_with ~suffix:")" field ->
      (String.sub field 0 i, String.sub field (i + 2) (String.length field - i - 3))
  | _ -> (field, "")

let merged_fact value = List.find_opt (fun f -> Text.contains value (f ^ ": ")) peer_fields

(* "Imported: YYYY-MM-DD from <origin>". *)
let parse_import line n =
  let bad =
    Error
      {
        line = n;
        message = "Invalid import provenance.";
        hint = "Write Imported: YYYY-MM-DD from <origin file or page and original item ID>.";
      }
  in
  match prefixed ~prefix:"Imported: " line with
  | None -> bad
  | Some rest -> (
      match cut rest " from " with
      | Some (day, origin) when trim origin <> "" -> (
          match Day.parse day with Some d -> Ok { date = d; origin = trim origin } | None -> bad)
      | _ -> bad)

(* "## Batch <date> · <mode>[ · queries: … · unreachable: …][ · shortfall: …]". *)
let parse_batch line n ~sources =
  let format =
    "## Batch YYYY-MM-DD \xc2\xb7 from zero | ongoing: <trigger>"
    ^ (if sources then
         " \xc2\xb7 queries: \"\xe2\x80\xa6\" \xc2\xb7 unreachable: <platforms or none>"
       else "")
    ^ " [ \xc2\xb7 shortfall: <what and why>]"
  in
  let bad =
    Error
      {
        line = n;
        message = "Batch heading does not match the format.";
        hint = "Write it as: " ^ format;
      }
  in
  match prefixed ~prefix:"## Batch " line with
  | None -> bad
  | Some rest -> (
      match split rest with
      | day :: mode :: more -> (
          match Day.parse day with
          | None ->
              Error
                {
                  line = n;
                  message = "Batch date " ^ quote day ^ " is not YYYY-MM-DD.";
                  hint = "Use the date of the research session, e.g. 2026-10-17.";
                }
          | Some date -> (
              let mode' =
                if mode = "from zero" then Some From_zero
                else
                  match prefixed ~prefix:"ongoing: " mode with
                  | Some t when trim t <> "" -> Some (Ongoing (trim t))
                  | _ -> None
              in
              match mode' with
              | None ->
                  Error
                    {
                      line = n;
                      message =
                        "Batch mode " ^ quote mode
                        ^ " is neither \"from zero\" nor \"ongoing: <trigger>\".";
                      hint = "Name the mode; an ongoing batch says what triggered it.";
                    }
              | Some mode -> (
                  let b =
                    { line = n; date; mode; queries = ""; unreachable = ""; shortfall = "" }
                  in
                  if not sources then
                    match more with
                    | [] -> Ok b
                    | [ s ] -> (
                        match prefixed ~prefix:"shortfall: " s with
                        | Some f when trim f <> "" -> Ok { b with shortfall = trim f }
                        | _ -> bad)
                    | _ -> bad
                  else
                    let tail = String.concat sep more in
                    let queries, unreachable, found =
                      match cut tail (sep ^ "unreachable: ") with
                      | Some (q, u) -> (q, u, true)
                      | None -> (tail, "", false)
                    in
                    let unreachable, shortfall =
                      match cut unreachable (sep ^ "shortfall: ") with
                      | Some (u, s) -> (u, Some (trim s))
                      | None -> (unreachable, None)
                    in
                    match (shortfall, prefixed ~prefix:"queries: " queries) with
                    | Some "", _ ->
                        Error
                          {
                            line = n;
                            message = "Empty shortfall in the batch heading.";
                            hint = "Say what is missing and why, or drop the field.";
                          }
                    | _, Some q when found && trim q <> "" && trim unreachable <> "" ->
                        Ok
                          {
                            b with
                            queries = trim q;
                            unreachable = trim unreachable;
                            shortfall = Option.value shortfall ~default:"";
                          }
                    | _ ->
                        Error
                          {
                            line = n;
                            message = "Voice batch heading lacks its queries or unreachable list.";
                            hint =
                              "List the searches and the platforms that could not be reached (or \
                               none): " ^ format;
                          })))
      | _ -> bad)

(* ── human-voices.md ── *)

let voice_format layer =
  Printf.sprintf
    "### %s001 \xc2\xb7 Platform (place) \xc2\xb7 %s \xc2\xb7 posted \
     YYYY-MM-DD|YYYY-MM|YYYY|unknown \xc2\xb7 fetched YYYY-MM-DD \xc2\xb7 via %s"
    (voice_prefix layer) (String.concat "|" authors) (String.concat "|" methods)

(* One voice from its heading at [i] ([None] without a valid ID); the index after it. *)
let parse_voice ~layer ls i =
  let n = i + 1 in
  let problems = ref [] in
  let add line message hint = problems := { line; message; hint } :: !problems in
  let bad () =
    add n "Voice heading does not match the format." ("Write it as: " ^ voice_format layer)
  in
  let fields = split (Option.value (prefixed ~prefix:"### " ls.(i)) ~default:ls.(i)) in
  let id = ref None
  and plat = ref ""
  and place = ref ""
  and author = ref ""
  and posted = ref None in
  let fetched = ref None and via = ref "" in
  (match fields with
  | [ f_id; f_platform; f_author; f_posted; f_fetched; f_via ] -> (
      let prefix = voice_prefix layer in
      (match entry_id f_id layer `Voice with
      | Some v -> id := Some v
      | None ->
          add n
            (Printf.sprintf "Voice ID %s is not %s followed by at least three digits." (quote f_id)
               prefix)
            (Printf.sprintf "Continue the sequence: %s001, %s002, \xe2\x80\xa6" prefix prefix));
      let p, pl = platform f_platform in
      plat := p;
      place := pl;
      if p = "" then
        add n "Voice has no platform."
          "Name the service it was posted on and, where it has one, the community: <platform> \
           (<community>)."
      else if
        String.exists (fun c -> c = '"' || c = '(' || c = ')') p
        || Text.contains p "\xe2\x80\x9c" || Text.contains p "\xe2\x80\x9d"
        || Utf8.length p > 32
      then
        add n
          ("Platform " ^ quote p ^ " reads like a place.")
          "Name the service only and put the thread, channel or page in parentheses: YouTube \
           (\"Tips for nights\"). Otherwise platform counts break.";
      author := f_author;
      if not (List.mem f_author authors) then
        add n
          (Printf.sprintf "Author type %s is not one of %s." (quote f_author)
             (String.concat ", " authors))
          "Pick the closest; adjacent covers people close to the problem who would not buy.";
      (match prefixed ~prefix:"posted " f_posted with
      | None -> bad ()
      | Some "unknown" -> ()
      | Some s -> (
          match posted_date s with
          | Some p -> posted := Some p
          | None ->
              add n
                ("Posted date " ^ quote s ^ " is not YYYY-MM-DD, YYYY-MM, YYYY or unknown.")
                "Give the date as precisely as the source shows it: \"5 years ago\" becomes a year."
          ));
      (match prefixed ~prefix:"fetched " f_fetched with
      | None -> bad ()
      | Some s -> (
          match Day.parse s with
          | Some d -> fetched := Some d
          | None ->
              add n
                ("Fetched date " ^ quote s ^ " is not YYYY-MM-DD.")
                "Use the day you opened the source."));
      match prefixed ~prefix:"via " f_via with
      | Some m when List.mem m methods -> via := m
      | _ ->
          add n
            (Printf.sprintf "Fetch method %s is not via %s." (quote f_via)
               (String.concat ", " methods))
            "Say how the source was obtained.")
  | _ -> bad ());
  let len = Array.length ls in
  let j = ref (i + 1) in
  let quote_lines = ref [] in
  while !j < len && String.starts_with ~prefix:">" ls.(!j) do
    let t = String.sub ls.(!j) 1 (String.length ls.(!j) - 1) in
    quote_lines := (match prefixed ~prefix:" " t with Some r -> r | None -> t) :: !quote_lines;
    incr j
  done;
  let text = String.concat "\n" (List.rev !quote_lines) in
  (* Ellipses, dots and spaces alone are no quote. *)
  let has_text =
    String.exists
      (fun c -> c <> '.' && c <> ' ')
      (Text.replace_all (trim text) ~sub:"\xe2\x80\xa6" ~by:"")
  in
  if not has_text then
    add n "Voice has no quote." "Copy the passage verbatim into lines that start with \">\".";
  let url = ref "" in
  (if !j < len then
     let raw = trim ls.(!j) in
     if String.length raw >= 2 && raw.[0] = '<' && raw.[String.length raw - 1] = '>' then (
       url := String.sub raw 1 (String.length raw - 2);
       if not (web_url !url) then
         add (!j + 1)
           ("Source " ^ quote !url ^ " is not an absolute web URL.")
           "Link the page where the quote can be reopened, in angle brackets.";
       incr j));
  if !url = "" then
    add n "Voice has no source URL after its quote."
      "Add the link on its own line, in angle brackets: <https://\xe2\x80\xa6>.";
  let observer = ref "" in
  (if !j < len then
     match prefixed ~prefix:"Observer note: " ls.(!j) with
     | Some note ->
         observer := trim note;
         incr j
     | None -> ());
  let imported = ref None in
  if !j < len && String.starts_with ~prefix:"Imported:" ls.(!j) then (
    (match parse_import ls.(!j) (!j + 1) with
    | Ok imp -> imported := Some imp
    | Error p -> problems := p :: !problems);
    incr j);
  ( Option.map
      (fun id ->
        {
          line = n;
          id;
          platform = !plat;
          place = !place;
          author = !author;
          posted = !posted;
          fetched = !fetched;
          via = !via;
          quote = text;
          url = !url;
          observer = !observer;
          imported = !imported;
          batch = None;
        })
      !id,
    !j,
    List.rev !problems )

(* The date of the batch being read: the latest valid heading's. *)
let current batches = match batches with (b : batch) :: _ -> Some b.date | [] -> None

let parse_voices ?(layer = Page) text =
  let ls = Md.lines text in
  let problems = ref [] in
  let add line message hint = problems := { line; message; hint } :: !problems in
  let title =
    match prefixed ~prefix:"# Human voices: " ls.(0) with
    | Some t when trim t <> "" -> trim t
    | _ ->
        add 1 "The file must start with \"# Human voices: <project>\"."
          "Restore the title line; the rest of the format hangs off it.";
        ""
  in
  let batches = ref [] and entries = ref [] in
  let i = ref 1 in
  let len = Array.length ls in
  while !i < len do
    let line = ls.(!i) and n = !i + 1 in
    if trim line = "" then incr i
    else if String.starts_with ~prefix:"## " line then (
      (match parse_batch line n ~sources:true with
      | Ok b -> batches := b :: !batches
      | Error p -> problems := p :: !problems);
      incr i)
    else if String.starts_with ~prefix:"|" line then (
      if !batches = [] then
        add n "Table outside a batch."
          "Put behaviour numbers in a table directly under their batch heading.";
      incr i)
    else if String.starts_with ~prefix:"### " line then (
      let v, next, ps = parse_voice ~layer ls !i in
      problems := List.rev_append ps !problems;
      Option.iter
        (fun (v : voice) ->
          if !batches = [] then
            add n "Voice before the first batch heading." "Every voice belongs to a dated batch.";
          entries := { v with batch = current !batches } :: !entries)
        v;
      i := next)
    else (
      add n
        ("Unexpected line: " ^ preview line)
        "Only batch headings, tables, voice headings, quote lines (\">\"), the source URL and an \
         observer note belong here. Quote continuation lines start with \">\" too.";
      incr i)
  done;
  ( { title; batches = List.rev !batches; entries = List.rev !entries },
    List.stable_sort (fun (a : problem) b -> compare a.line b.line) (List.rev !problems) )

(* ── competitor-analysis.md ── *)

let parse_peer_heading ~layer line n =
  let prefix = peer_prefix layer in
  let format =
    Printf.sprintf
      "### %s001 \xc2\xb7 <name> \xc2\xb7 https://\xe2\x80\xa6 \xc2\xb7 fetched YYYY-MM-DD \
       \xc2\xb7 via %s"
      prefix (String.concat "|" methods)
  in
  match split (Option.value (prefixed ~prefix:"### " line) ~default:line) with
  | [ f_id; f_name; f_url; f_fetched; f_via ] ->
      let problems = ref [] in
      let add message hint = problems := { line = n; message; hint } :: !problems in
      let strip_angles s =
        let s =
          if String.starts_with ~prefix:"<" s then String.sub s 1 (String.length s - 1) else s
        in
        if String.ends_with ~suffix:">" s then String.sub s 0 (String.length s - 1) else s
      in
      let url = strip_angles f_url and name = trim f_name in
      let id = entry_id f_id layer `Peer in
      if id = None then
        add
          (Printf.sprintf "Peer ID %s is not %s followed by at least three digits." (quote f_id)
             prefix)
          (Printf.sprintf "Continue the sequence: %s001, %s002, \xe2\x80\xa6" prefix prefix);
      if name = "" then add "Peer has no name." "Name the product or page.";
      if not (web_url url) then
        add ("Peer URL " ^ quote url ^ " is not an absolute web URL.") "Link the page you analyzed.";
      let fetched =
        match prefixed ~prefix:"fetched " f_fetched with
        | None ->
            add "Peer heading lacks its fetched date." ("Write it as: " ^ format);
            None
        | Some s -> (
            match Day.parse s with
            | Some d -> Some d
            | None ->
                add
                  ("Fetched date " ^ quote s ^ " is not YYYY-MM-DD.")
                  "Use the day you opened the page.";
                None)
      in
      let via =
        match prefixed ~prefix:"via " f_via with
        | Some m when List.mem m methods -> m
        | _ ->
            add
              (Printf.sprintf "Fetch method %s is not via %s." (quote f_via)
                 (String.concat ", " methods))
              "Say how the page was obtained.";
            ""
      in
      ( Option.map
          (fun id ->
            { line = n; id; name; url; fetched; via; facts = []; imported = None; batch = None })
          id,
        List.rev !problems )
  | _ ->
      ( None,
        [
          {
            line = n;
            message = "Peer heading does not match the format.";
            hint = "Write it as: " ^ format;
          };
        ] )

(* The part of competitor-analysis.md a line is in. *)
type part = Opening | Peer | Grid | Baseline | Gaps

let parse_competitors ?(layer = Page) text =
  let ls = Md.lines text in
  let problems = ref [] in
  let add line message hint = problems := { line; message; hint } :: !problems in
  let title =
    match prefixed ~prefix:"# Competitor analysis: " ls.(0) with
    | Some t when trim t <> "" -> trim t
    | _ ->
        add 1 "The file must start with \"# Competitor analysis: <project>\"."
          "Restore the title line.";
        ""
  in
  let batches = ref [] and entries = ref [] in
  let grid = ref [] and grid_line = ref 0 and baseline = ref [] and gaps = ref [] in
  let kept_grid = ref []
  and kept_grid_line = ref 0
  and kept_baseline = ref ""
  and kept_gaps = ref [] in
  let flush () =
    if !grid_line > 0 then (
      kept_grid := List.rev !grid;
      kept_grid_line := !grid_line);
    if !baseline <> [] then kept_baseline := String.concat " " (List.rev !baseline);
    if !gaps <> [] then kept_gaps := List.rev !gaps;
    grid := [];
    grid_line := 0;
    baseline := [];
    gaps := []
  in
  let section = ref Opening in
  (* The peer being read, its facts newest first. *)
  let update_last f = match !entries with p :: rest -> entries := f p :: rest | [] -> () in
  for i = 1 to Array.length ls - 1 do
    let line = ls.(i) and n = i + 1 in
    if trim line = "" then ()
    else if String.starts_with ~prefix:"## " line then (
      flush ();
      section := Opening;
      match parse_batch line n ~sources:false with
      | Ok b -> batches := b :: !batches
      | Error p -> problems := p :: !problems)
    else if line = "### Grid after this batch" then (
      section := Grid;
      grid_line := n)
    else if line = "### Baseline" then section := Baseline
    else if line = "### Gaps" then section := Gaps
    else if String.starts_with ~prefix:"### " line then (
      section := Peer;
      let p, ps = parse_peer_heading ~layer line n in
      problems := List.rev_append ps !problems;
      Option.iter
        (fun (p : peer) ->
          if !batches = [] then
            add n "Peer before the first batch heading." "Every peer belongs to a dated batch.";
          entries := { p with batch = current !batches } :: !entries)
        p)
    else if !section = Peer && String.starts_with ~prefix:"Imported:" line && !entries <> [] then
      match !entries with
      | p :: _ when p.imported <> None ->
          add n "Duplicate import provenance." "Keep one Imported line per item."
      | _ -> (
          match parse_import line n with
          | Ok imp -> update_last (fun p -> { p with imported = Some imp })
          | Error pr -> problems := pr :: !problems)
    else if !section = Peer && String.starts_with ~prefix:"- " line then (
      if !entries <> [] then
        let body = String.sub line 2 (String.length line - 2) in
        let key, value, ok =
          match cut body ": " with Some (k, v) -> (k, v, true) | None -> (body, "", false)
        in
        let p = List.hd !entries in
        if (not ok) || not (List.mem key peer_fields) then
          add n
            ("Unknown peer fact " ^ quote key ^ ".")
            ("Use one line per fact: " ^ String.concat ", " peer_fields ^ ".")
        else if List.mem_assoc key p.facts then
          add n ("Peer fact " ^ key ^ " appears twice.") "Keep one line per fact."
        else if trim value = "" then
          add n ("Peer fact " ^ key ^ " is empty.") "Record what the page shows, or none."
        else
          match merged_fact value with
          | Some other ->
              add n
                ("Peer fact " ^ key ^ " also holds " ^ other ^ ".")
                "Put every fact on its own \"- Fact: value\" line."
          | None -> update_last (fun p -> { p with facts = (key, trim value) :: p.facts }))
    else if !section = Grid && String.starts_with ~prefix:"|" line then
      match Md.cells line with
      | [ col; value; count ] -> (
          let is_rule = String.for_all (fun c -> c = '-' || c = ':' || c = ' ') col in
          if col = "Column" || is_rule then ()
          else
            match entry_count count with
            | Some peers when List.mem col peer_fields && value <> "" ->
                grid := { line = n; column = col; value; peers } :: !grid
            | _ ->
                add n
                  ("Grid row " ^ preview line ^ " is not | <fact> | <value> | <count> |.")
                  "Use a peer fact as the column and a whole number of peers.")
      | _ ->
          add n "Grid rows have three cells: column, value, peers."
            "Write: | Opening | headline promise | 7 |"
    else if !section = Baseline then baseline := trim line :: !baseline
    else if !section = Gaps && String.starts_with ~prefix:"- " line then
      gaps := trim (String.sub line 2 (String.length line - 2)) :: !gaps
    else
      add n
        ("Unexpected line: " ^ preview line)
        (if !section = Peer then
           "A peer is a heading plus one \"- Fact: value\" line per fact. A caveat about what you \
            could see goes into the fact it limits: \"- Type: not visible in the gallery\"."
         else
           "Peers are a heading plus one \"- Fact: value\" line per fact; then the grid table, the \
            baseline paragraph and the gaps list.")
  done;
  flush ();
  ( {
      title;
      batches = List.rev !batches;
      entries = List.rev_map (fun p -> { p with facts = List.rev p.facts }) !entries;
      grid = !kept_grid;
      grid_line = !kept_grid_line;
      baseline = !kept_baseline;
      gaps = !kept_gaps;
    },
    List.stable_sort (fun (a : problem) b -> compare a.line b.line) (List.rev !problems) )

(* ── Tests ── *)

(* Verbatim text as quote lines that read back as exactly the same text. *)
let%fixture blockquote text =
  Text.replace_all text ~sub:"\r\n" ~by:"\n"
  |> String.split_on_char '\n'
  |> List.map (fun l -> if l = "" then ">" else "> " ^ l)
  |> String.concat "\n"

let%test "IDs: a layer, a kind and a number above zero, written with three digits at least" =
  List.for_all
    (fun (s, want) -> Option.map Id.to_string (Id.of_string s) = want)
    [
      ("V012", Some "V012");
      ("SP003", Some "SP003");
      ("SV0007", Some "SV007");
      ("P123456", Some "P123456");
      ("V12", None);
      ("V000", None);
      ("X001", None);
      ("SV", None);
      ("S001", None);
      ("V1234567", None);
      ("V01a", None);
      ("", None);
    ]
  &&
  match Id.of_string "SP003" with
  | Some { layer = Site; kind = `Peer; n = 3 } -> true
  | _ -> false

let%test "an import line names its date and origin" =
  (match parse_import "Imported: 2026-10-17 from home V014" 3 with
    | Ok i -> i.origin = "home V014" && Day.to_string i.date = "2026-10-17"
    | Error _ -> false)
  && List.for_all
       (fun line -> Result.is_error (parse_import line 1))
       [ "Imported: nonsense"; "Imported: 2026-10-17 from "; "Imported: 2026-02-30 from home V014" ]

let%test "an entry without a valid ID is dropped, its format problem named" =
  let v, ps =
    parse_voices
      "# Human voices: X\n\n\
       ## Batch 2026-10-17 \xc2\xb7 from zero \xc2\xb7 queries: \"q\" \xc2\xb7 unreachable: none\n\n\
       ### V000 \xc2\xb7 Reddit \xc2\xb7 buyer \xc2\xb7 posted 2021 \xc2\xb7 fetched 2026-10-17 \
       \xc2\xb7 via fetch\n\
       > a voice\n\
       <https://www.forum-espresso.net/1>\n\n\
       ### V001 \xc2\xb7 Reddit \xc2\xb7 buyer \xc2\xb7 posted 2021 \xc2\xb7 fetched 2026-10-17 \
       \xc2\xb7 via fetch\n\
       > a voice\n\
       <https://www.forum-espresso.net/2>\n"
  in
  List.map (fun (e : voice) -> Id.to_string e.id) v.entries = [ "V001" ]
  && List.exists (fun (p : problem) -> p.line = 5 && Text.contains p.message "V000") ps
  && List.for_all
       (fun (e : voice) -> e.batch = Day.parse "2026-10-17" && e.posted <> None)
       v.entries

let%prop "verbatim text survives as a quote, whatever it holds [budget 200ms: 300 texts]" =
 fun (text : string) ->
  let text = Text.replace_all text ~sub:"\r" ~by:"" in
  let file =
    "# Human voices: X\n\n\
     ## Batch 2026-10-17 \xc2\xb7 from zero \xc2\xb7 queries: \"q\" \xc2\xb7 unreachable: none\n\n\
     ### V001 \xc2\xb7 Reddit \xc2\xb7 buyer \xc2\xb7 posted unknown \xc2\xb7 fetched 2026-10-17 \
     \xc2\xb7 via fetch\n" ^ blockquote text ^ "\n<https://www.forum-espresso.net/a>\n"
  in
  match (fst (parse_voices file)).entries with [ e ] -> e.quote = text | _ -> false

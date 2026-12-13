(* The guidance agents read (section 11): the skills, the root SKILL.md, the AGENTS.md lfm init writes
   and every rule's help name only what lfm has and plant no defaults. Tests only. *)

let%test "the root SKILL.md names every skill, and only commands and topics lfm has" =
  let module S = Lfm_skills.Skills in
  let text = S.root in
  let words_after prefix =
    let rec go i acc =
      match Lfm_base.Text.find ~from:i text prefix with
      | None -> acc
      | Some a ->
          let s = a + String.length prefix in
          let e = ref s in
          while
            !e < String.length text && ((text.[!e] >= 'a' && text.[!e] <= 'z') || text.[!e] = '-')
          do
            incr e
          done;
          go !e (String.sub text s (!e - s) :: acc)
    in
    go 0 []
  in
  let commands = List.map (fun (c : Spec.command) -> c.name) Spec.commands in
  (match S.frontmatter text with
    | Ok (name, d) ->
        name = "lfm"
        && Lfm_base.Utf8.length d >= 200
        && Lfm_base.Utf8.length d <= 1024
        && Lfm_base.Text.contains d "Use when"
        && Lfm_base.Text.contains d "Not for"
    | Error _ -> false)
  && List.for_all (fun t -> Lfm_base.Text.contains text ("lfm-" ^ t)) (S.topics ())
  && List.for_all (fun w -> w = "" || List.mem w commands) (words_after "`lfm ")
  && List.for_all
       (fun w -> w = "" || w = "install" || List.mem w (S.topics ()))
       (words_after "`lfm skills ")

(* Any concrete look in guidance becomes what a generator makes: a font, a colour, a style word or an
   example value is copied, not considered. Guidance names criteria, quantities and slots. *)
let%fixture common_families =
  [
    "lora";
    "literata";
    "georgia";
    "garamond";
    "eb garamond";
    "source serif";
    "source sans";
    "ibm plex";
    "ibm plex sans";
    "merriweather";
    "playfair";
    "playfair display";
    "helvetica";
    "verdana";
    "times new roman";
    "noto sans";
    "noto serif";
    "nunito";
    "raleway";
    "work sans";
    "oswald";
    "libre baskerville";
    "crimson";
  ]

let%fixture registers =
  [
    "modern";
    "premium";
    "clean";
    "minimal";
    "minimalist";
    "elegant";
    "sleek";
    "luxury";
    "luxurious";
    "bold";
    "playful";
    "warm";
    "cozy";
    "friendly";
    "professional";
    "sophisticated";
    "vibrant";
    "fresh";
    "edgy";
    "classic";
    "timeless";
    "editorial";
    "technical";
    "corporate";
    "trendy";
    "stylish";
    "chic";
    "rustic";
    "whimsical";
    "quirky";
    "calm";
    "airy";
    "quiet";
  ]

(* The uses of those words that name no style, each with why. *)
let%fixture allowed =
  [
    ("warm", "never cream, beige, ivory or other warm off-whites", "a prohibited colour range");
    ("warm", "warm off-whites and", "a prohibited colour range");
    ("professional", "a professional answering", "a research role of who wrote a voice");
    ("bold", "regular, bold, italic and bold italic", "the four faces of a font family");
    ("bold", "`headings:` bold or regular", "a document Look line's two choices");
    ("bold", "<family>-bold.ttf", "a font file's name");
    ("bold", "`**bold**`", "Markdown syntax");
    ("bold", "row starting in bold", "Markdown that marks a table's total row");
  ]

let%fixture word_char c =
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_'

(* [w] in [s] with neither a word character nor [extra] beside it. *)
let%fixture whole ?(extra = "") s w =
  let n = String.length s and m = String.length w in
  let edge i = i < 0 || i >= n || not (word_char s.[i] || String.contains extra s.[i]) in
  let rec go i =
    match Lfm_base.Text.find ~from:i s w with
    | Some k -> (edge (k - 1) && edge (k + m)) || go (k + 1)
    | None -> false
  in
  m > 0 && go 0

let%fixture colour_value line =
  let n = String.length line in
  let hex i =
    let rec count j =
      if j < n && String.contains "0123456789abcdefABCDEF" line.[j] then count (j + 1) else j
    in
    let e = count (i + 1) in
    let len = e - i - 1 in
    len >= 3 && len <= 8
    && (i = 0 || not (word_char line.[i - 1] || line.[i - 1] = '&'))
    && (e >= n || not (word_char line.[e] || line.[e] = '-'))
  in
  let rec hashes i =
    match String.index_from_opt line i '#' with Some k -> hex k || hashes (k + 1) | None -> false
  in
  hashes 0
  || List.exists
       (fun f ->
         whole line (f ^ "(")
         || Lfm_base.Text.contains line (" " ^ f ^ "(")
         || String.starts_with ~prefix:(f ^ "(") line)
       [ "rgb"; "rgba"; "hsl"; "hsla"; "oklch"; "oklab"; "lab"; "lch" ]

let%fixture example_value line =
  List.exists
    (fun lead ->
      let rec go i =
        match Lfm_base.Text.find ~from:i line lead with
        | None -> false
        | Some k ->
            let j = ref (k + String.length lead) in
            while !j < String.length line && String.contains " :," line.[!j] do
              incr j
            done;
            !j > k + String.length lead
            && !j < String.length line
            && (line.[!j] = '"'
               || Lfm_base.Text.at line !j "\xe2\x80\x9c"
               || (line.[!j] >= 'A' && line.[!j] <= 'Z'))
            || go (k + 1)
      in
      go 0)
    [ "e.g."; "for example"; "such as" ]

(* The font names and style words that occur in a text at all: only these are looked for line by
   line. One call for many texts narrows them once for all. *)
let%fixture present text =
  let low = String.lowercase_ascii text in
  let keep l = List.filter (fun w -> Lfm_base.Text.contains low w) l in
  (keep (Lfm_palette.Stock.families @ common_families), keep registers)

let%fixture plants ?(styles = true) ?within text used =
  let fonts, registers = match within with Some w -> w | None -> present text in
  List.concat
    (List.mapi
       (fun n line ->
         let low = String.lowercase_ascii line in
         let at kind what =
           Printf.sprintf "%s %S in line %d: %s" kind what (n + 1) (String.trim line)
         in
         List.filter_map
           (fun f ->
             if
               (not (String.starts_with ~prefix:"-" f))
               && f <> "sans-serif" && f <> "monospace" && whole ~extra:"-" low f
             then Some (at "font" f)
             else None)
           fonts
         @ (if colour_value line then [ at "colour" line ] else [])
         @ (if example_value line then [ at "example value" line ] else [])
         @
         if not styles then []
         else
           List.filter_map
             (fun w ->
               if not (whole low w) then None
               else
                 match
                   List.find_opt
                     (fun (aw, phrase, _) -> aw = w && Lfm_base.Text.contains low phrase)
                     allowed
                 with
                 | Some ((_, phrase, _) as a) ->
                     Hashtbl.replace used phrase ();
                     ignore a;
                     None
                 | None -> Some (at "style word" w))
             registers)
       (String.split_on_char '\n' text))

let%test
    "guidance plants no defaults: skills, the root SKILL.md and the AGENTS.md lfm init writes \
     [budget 150ms: ten skills rendered and every line scanned]" =
  let used = Hashtbl.create 8 in
  let texts =
    ("SKILL.md", Lfm_skills.Skills.root)
    :: ("AGENTS.md", Lfm_compile.Init.agents)
    :: List.map
         (fun (s : Lfm_skills.Skills.skill) -> ("skill " ^ s.topic, s.text))
         (Lfm_skills.Skills.all ~version:"dev")
  in
  let found =
    List.concat_map (fun (name, t) -> List.map (fun p -> name ^ ": " ^ p) (plants t used)) texts
  in
  List.iter prerr_endline found;
  let unused = List.filter (fun (_, phrase, _) -> not (Hashtbl.mem used phrase)) allowed in
  List.iter
    (fun (w, p, _) -> prerr_endline (Printf.sprintf "allowed phrase never used: %s %S" w p))
    unused;
  found = [] && unused = []

(* Example values in rule help that name what the rule detects, so an author recognises a finding. *)
let%fixture allowed_hints = [ "such as \"trusted by\""; "such as \"Learn more\"" ]

let%test
    "no rule's summary or help suggests a font, a colour or an example value [budget 150ms: every \
     rule's help scanned]" =
  let used = Hashtbl.create 1 in
  let text r =
    List.fold_left
      (fun t h -> Lfm_base.Text.replace_all t ~sub:h ~by:"")
      (Lfm_base.Rule.summary r ^ "\n" ^ Option.value ~default:"" (Lfm_base.Rule.help r))
      allowed_hints
  in
  let rules = Lfm_base.Rule.catalogue () in
  let within = present (String.concat "\n" (List.map text rules)) in
  let found =
    List.concat_map
      (fun r ->
        List.map
          (fun p -> Lfm_base.Rule_id.to_string (Lfm_base.Rule.id r) ^ ": " ^ p)
          (plants ~styles:false ~within (text r) used))
      rules
  in
  List.iter prerr_endline found;
  found = []

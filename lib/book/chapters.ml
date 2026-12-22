open Lfm_base
module P = Lfm_lang.Prose
module S = Lfm_lang.Split
module R = Lfm_lang.Reader

type text = { row : Plan.row; path : string; source : string }

type result = {
  findings : Diagnostic.t list;
  measures : (int * R.measure list) list;
  unknown : (string * int) list;
}

let words source =
  List.fold_left (fun a (b : P.block) -> a + S.word_count b.text) 0 (P.of_markdown source)

let first_heading source =
  List.find_map
    (fun l ->
      let l = String.trim l in
      if String.starts_with ~prefix:"# " l then
        Some (String.trim (String.sub l 2 (String.length l - 2)), l)
      else None)
    (String.split_on_char '\n' source)

let lower = Lfm_lang.Freq.normalise

(* Runs of [n] normalised words, as keys. *)
let grams n ws =
  let a = Array.of_list ws in
  List.init
    (max 0 (Array.length a - n + 1))
    (fun i -> String.concat " " (Array.to_list (Array.sub a i n)))

let bleed_n = 6

module Words = Lfm_base.Strings.Tbl

(* The first run of [n] of the words [ws] that [grams] holds, in order. Only a run whose every word
   is in [vocab] can be one, so no other run is joined into a string. *)
let first_gram n ~vocab ~grams ws =
  let a = Array.of_list ws in
  let rec go j run =
    if j >= Array.length a then None
    else
      let run = if Words.mem vocab a.(j) then run + 1 else 0 in
      if run < n then go (j + 1) run
      else
        let g = String.concat " " (Array.to_list (Array.sub a (j - n + 1) n)) in
        if Words.mem grams g then Some g else go (j + 1) run
  in
  go 0 0

(* A common word of the language in some form: listed itself, listed without an inflection ending
   ("Tellern", "Stuhls"), or a compound ending in a listed word of four letters or more ("Großvater",
   "Glastür" does not: three). German writes most nouns this way; a name rarely ends in one. *)
let common ~lang w =
  let listed x = Lfm_lang.Freq.zipf ~lang x <> None in
  let n = Utf8.length w in
  let endings =
    match lang with "de" -> [ "es"; "en"; "er"; "e"; "n"; "s" ] | _ -> [ "es"; "s" ]
  in
  let stem x =
    List.exists
      (fun e ->
        String.ends_with ~suffix:e x
        && String.length x > String.length e + 2
        && listed (String.sub x 0 (String.length x - String.length e)))
      endings
  in
  let rec tail k =
    k <= n - 4
    &&
    let t = Utf8.sub w k (n - k) in
    listed t || stem t || tail (k + 1)
  in
  listed w || stem w || (n >= 7 && tail 3)

(* "Sabines", "Konrad's": a known name with its possessive ending. *)
let possessive known w =
  let strip suffix =
    String.ends_with ~suffix w
    && Strings.Tbl.mem known (lower (String.sub w 0 (String.length w - String.length suffix)))
  in
  strip "s" || strip "'s" || strip "\xe2\x80\x99s"

(* The name without a possessive ending, so "Isolde's" counts as Isolde. *)
let base w =
  List.fold_left
    (fun w suffix ->
      if String.ends_with ~suffix w then String.sub w 0 (String.length w - String.length suffix)
      else w)
    w [ "'s"; "\xe2\x80\x99s" ]

let names_are_capitalised lang = lang <> "de"

(* A name recurs across the book; a rare capitalised noun mostly does not. *)
let min_mentions = 3

(* Capitalised words used mid-sentence that are names: not a common word of the language in any
   case, not known to the plan. *)
let names_in ~lang ~known blocks =
  let counts = Strings.Tbl.create 16 in
  List.iter
    (fun (b : P.block) ->
      List.iter
        (fun s ->
          match S.words s with
          | [] | [ _ ] -> ()
          | _ :: rest ->
              List.iter
                (fun w ->
                  let c, _ = Utf8.decode w 0 in
                  if
                    Utf8.lower_cp c <> c
                    && String.length w >= 3
                    && (not (Strings.Tbl.mem known (lower w)))
                    && (not (common ~lang w))
                    && not (possessive known w)
                  then
                    let w = base w in
                    Strings.Tbl.replace counts w
                      (1 + Option.value (Strings.Tbl.find_opt counts w) ~default:0))
                rest)
        (S.sentence_texts ~lang b.text))
    blocks;
  Strings.Tbl.fold (fun w n acc -> (w, n) :: acc) counts []

(* A claim that needs its source: a percentage, a study or survey, "according to", a statute. Plain
   numbers are not claims: a guide's worked example ("a $150 cleaning charge") invents them on
   purpose. Measured on the first nonfiction trial: flagging every number reported example sums,
   dialogue and paragraphs whose links the check could not see. *)
let claim_words =
  [
    "percent";
    "prozent";
    "study";
    "studies";
    "studie";
    "studien";
    "survey";
    "surveys";
    "umfrage";
    "researchers";
    "forscher";
    "statistics";
    "statistik";
  ]

(* Whether [text]'s bytes from [a], lowercased as ASCII, spell [w]. *)
let rec spells text a w i =
  i = String.length w
  || Char.lowercase_ascii (String.unsafe_get text (a + i)) = String.unsafe_get w i
     && spells text a w (i + 1)

let rec claim_word text a len = function
  | [] -> false
  | w :: ws -> (String.length w = len && spells text a w 0) || claim_word text a len ws

(* Each word is compared where it stands; the text is lowercased only for the phrases. *)
let claim text =
  Text.contains text "%" || Text.contains text "\xc2\xa7"
  || S.fold_words (fun found a b -> found || claim_word text a (b - a) claim_words) false text
  ||
  let low = String.lowercase_ascii text in
  List.exists (Text.contains low) [ "according to"; "laut einer" ]

(* The Markdown paragraph a prose block comes from: its line to the next blank line, links and
   footnote markers still in it. *)
let raw lines (b : P.block) =
  let n = Array.length lines in
  let rec go i acc =
    if i >= n || String.trim lines.(i) = "" then List.rev acc else go (i + 1) (lines.(i) :: acc)
  in
  String.concat "\n" (go (max 0 (b.line - 1)) [])

(* A reader can follow a link or a footnote; a research ID means nothing to them. *)
(* Research IDs left in a chapter's source, with their lines. *)
let ids source =
  List.concat
    (List.mapi
       (fun i line -> List.map (fun id -> (i + 1, id)) (Lfm_concept.Concept.citations line))
       (String.split_on_char '\n' source))

let sourced raw = Text.contains raw "http" || Text.contains raw "[^"

(* copy.machine on nonfiction chapters (spec/book.md §5.2), where it is calibrated: the AI-text
   estimate a page's copy gets, one finding per chapter at its strongest passage. Fiction is left out
   until the model's corpus covers it. Each chapter is estimated in its own domain with the rest of
   its checks: counting features and ranking passages are OCaml work that one call would do on one
   core (about two thirds of the estimate's CPU time on a 55,000-word book); the patterns and the
   reference tables are built once per process either way. *)
let machine ?model ~lang (chapters : (text * P.block list) list) =
  let located =
    List.map
      (fun ((t : text), blocks) ->
        ( t,
          Array.of_list
            (List.map (fun (b : P.block) -> (b.text, Diagnostic.file ~line:b.line t.path)) blocks)
        ))
      chapters
  in
  match
    Lfm_lang.Machine.analyze ?model
      (List.map (fun (_, bs) -> (lang, Array.to_list (Array.map fst bs))) located)
  with
  | Error e ->
      [
        Rule.report Base_rules.internal
          ("copy.machine could not read the chapters: " ^ e)
          ~fix:"Report this to lfm with the chapter that caused it.";
      ]
  | Ok results ->
      List.concat
        (List.map2
           (fun ((t : text), bs) r ->
             match Lfm_check.Site.machine_finding ~justify:false r bs with
             | None -> []
             | Some (at, message, fix) ->
                 [
                   Rule.report Lfm_check.Site.machine ~at message
                     ~fix:
                       (fix
                       ^ Printf.sprintf " Check the rewrite with lfm tools slop %s."
                           (Fs.relative ~base:(Sys.getcwd ()) t.path));
                 ])
           located results)

let check ?(par = Lfm_par.sequential) ~lang ~(plan : Plan.t) ~concept ~known texts =
  let known_tbl = Strings.Tbl.create 64 in
  List.iter
    (fun n -> List.iter (fun w -> Strings.Tbl.replace known_tbl (lower w) ()) (S.words n))
    (Plan.names plan @ known @ [ plan.title ]);
  (* The concept's word runs, without the rows of names. *)
  let concept_grams = Words.create 1024 and concept_words = Words.create 1024 in
  List.iter
    (fun (b : P.block) ->
      let ws = List.map lower (S.words b.text) in
      List.iter (fun w -> Words.replace concept_words w ()) ws;
      List.iter (fun g -> Words.replace concept_grams g ()) (grams bleed_n ws))
    (P.of_markdown concept);
  let ai = Meta.about_ai ~lang plan in
  let one (t : text) =
    let found = ref [] in
    let add ?(rule = Book_rules.chapter) line msg fix =
      found := Rule.at rule t.path ~line msg ~fix :: !found
    in
    let blocks = P.of_markdown t.source in
    let prose = List.filter (fun (b : P.block) -> S.word_count b.text > 0) blocks in
    let n = List.fold_left (fun a (b : P.block) -> a + S.word_count b.text) 0 prose in
    (match first_heading t.source with
    | Some (h, _) when Text.equal_ci h t.row.title -> ()
    | Some (h, _) ->
        add 1
          (Printf.sprintf "The chapter's title %s differs from its row's %s." (Text.quote h)
             (Text.quote t.row.title))
          "Use the row's title, or change the row first."
    | None ->
        add 1 "The chapter has no # title line." (Printf.sprintf "Start it with # %s." t.row.title));
    let lo = int_of_float (float_of_int t.row.words *. (1. -. Plan.tolerance))
    and hi = int_of_float (float_of_int t.row.words *. (1. +. Plan.tolerance)) in
    if n < lo || n > hi then
      add 1
        (Printf.sprintf "The chapter has %d words; its row plans %d (%d to %d)." n t.row.words lo hi)
        (if n < lo then
           "Write the scenes the row needs, or lower the row's target if the plan changed."
         else "Cut what the row does not need, or split the chapter in the plan first.");
    let text = String.concat "\n" (List.map (fun (b : P.block) -> b.text) prose) in
    let low = lower text in
    List.iter
      (fun name ->
        let ws = S.words name in
        if
          ws <> [] && Some name <> plan.narrator
          && not (List.exists (fun w -> Text.contains low (lower w)) ws)
        then
          add ~rule:Book_rules.chapter_cast 1
            (Printf.sprintf "%s is on stage in the row but never appears." name)
            "Bring them in, or take them off the row.")
      t.row.on_stage;
    (* Research IDs are the owner's notes; the reader would see them as they are. *)
    List.iteri
      (fun k (line, id) ->
        if k < 3 then
          add line
            (Printf.sprintf "The research ID %s is in the text, where readers see it as it is."
               (Lfm_research.Research.Id.to_string id))
            "Cite the source itself in a footnote ([^1] at the claim, [^1]: author, title, year, \
             link below), then delete the ID.")
      (ids t.source);
    (* Plan text in the prose. *)
    let bled = ref 0 in
    List.iter
      (fun (b : P.block) ->
        if !bled < 3 then
          match
            first_gram bleed_n ~vocab:concept_words ~grams:concept_grams
              (List.map lower (S.words b.text))
          with
          | Some g ->
              incr bled;
              add ~rule:Book_rules.bleed b.line
                (Printf.sprintf "The prose repeats the plan word for word: %s." (Text.quote g))
                "Write the moment the plan describes in the chapter's own words."
          | None -> ())
      prose;
    (* The tells of generated text, as every deliverable's prose is read; claims without a source
       are book.sources' below. *)
    List.iter
      (fun (line, message, fix) -> add ~rule:Book_rules.reader line message fix)
      (Lfm_lang.Tells.findings
         ~kinds:Lfm_lang.Tells.[ Stock; Marked; Repeated ]
         ~lang
         (List.map (fun (b : P.block) -> (b.line, b.text)) prose));
    (* What the book never prints: AI, how it was made, hedges, drafting text. *)
    found :=
      List.rev_append
        (Meta.findings ~file:t.path ~what:"The chapter"
           (Lfm_lang.Leak.scan ~lang ~fiction:(plan.kind = Plan.Fiction) ~ai ~hedges:true t.source))
        !found;
    (* Sources, in nonfiction. *)
    if plan.kind = Plan.Nonfiction then begin
      let lines = Array.of_list (String.split_on_char '\n' t.source) in
      List.iter
        (fun (b : P.block) ->
          if claim b.text && not (sourced (raw lines b)) then
            add ~rule:Book_rules.sources b.line
              "A number, study or quotation with no source in its paragraph."
              "Put a footnote at the claim ([^1], and [^1]: author, title, year, link at the end), \
               or link the words the claim rests on; or cut the claim.")
        (List.filter (fun (b : P.block) -> S.word_count b.text >= 8) prose)
    end;
    (* The reader model. *)
    let kind = match plan.kind with Plan.Fiction -> R.Fiction | Plan.Nonfiction -> R.Prose in
    let co = Lfm_lang.Cohesion.measure ~lang (List.map (fun (b : P.block) -> b.text) prose) in
    let ms = R.read ~lang ~kind co in
    (* One finding per chapter: the measures are one reading, not separate faults. *)
    (match R.warned ms with
    | [] -> ()
    | warned ->
        let one (m : R.measure) =
          let lo, _, hi = m.band in
          Printf.sprintf "%s %s (%.2f; human %.2f to %.2f)" m.name
            (if m.verdict = R.Low then "low" else "high")
            m.value lo hi
        in
        add ~rule:Book_rules.reader 1
          (Printf.sprintf "The chapter reads outside human %s on %d measures: %s."
             (match kind with R.Fiction -> "fiction" | R.Prose -> "prose")
             (List.length warned)
             (String.concat ", " (List.map one warned)))
          (Printf.sprintf
             "Run lfm tools read %s for the passages and what to do; redraft the scenes, never \
              toward the number."
             (Fs.relative ~base:(Sys.getcwd ()) t.path)));
    let unknown = names_in ~lang ~known:known_tbl prose in
    if plan.kind = Plan.Nonfiction then
      found := List.rev_append (machine ~lang [ (t, blocks) ]) !found;
    (List.rev !found, (t.row.n, ms), unknown)
  in
  let results = Lfm_par.map ~heavy:true par one texts in
  let unknown = Hashtbl.create 16 in
  List.iter
    (fun (_, _, u) ->
      List.iter
        (fun (w, n) ->
          Hashtbl.replace unknown w (n + Option.value (Hashtbl.find_opt unknown w) ~default:0))
        u)
    results;
  (* "Deryas" is Derya's genitive: counted as Derya when both are candidates. *)
  Hashtbl.iter
    (fun w n ->
      if String.ends_with ~suffix:"s" w then
        let b = String.sub w 0 (String.length w - 1) in
        match Hashtbl.find_opt unknown b with
        | Some m ->
            Hashtbl.replace unknown b (m + n);
            Hashtbl.replace unknown w 0
        | None -> ())
    (Hashtbl.copy unknown);
  let unknown =
    List.sort
      (fun (a, x) (b, y) -> compare (y, a) (x, b))
      (Hashtbl.fold (fun w n acc -> if n >= min_mentions then (w, n) :: acc else acc) unknown [])
  in
  (* German capitalises every noun, so a rare noun and a name look alike: its unknown names go to
     the context packet, not to a finding (spec/book.md §5.2: measured precision 2 of 9). *)
  let canon =
    if not (names_are_capitalised lang) then []
    else
      List.map
        (fun (t : text) ->
          let mine = List.filter (fun (w, _) -> Text.contains t.source w) unknown in
          (mine, t))
        texts
      |> List.filter_map (fun (mine, (t : text)) ->
          match mine with
          | [] -> None
          | _ ->
              Some
                (Rule.at Book_rules.canon t.path ~line:1
                   (Printf.sprintf "Names the plan does not know: %s."
                      (String.concat ", "
                         (List.map
                            (fun (w, n) -> Printf.sprintf "%s (%d× in the book)" w n)
                            (List.filteri (fun i _ -> i < 6) mine))))
                   ~fix:
                     "Add each to Canon (or Cast) with what the reader must not see contradicted, \
                      or correct the spelling."))
  in
  {
    findings = List.concat_map (fun (f, _, _) -> f) results @ canon;
    measures = List.map (fun (_, m, _) -> m) results;
    unknown;
  }

(* ── Tests ── *)

let%test "a claim: a percentage, a statute, a study as a word, never inside another word" =
  claim "In 2024, 42 % of renters lost part of it."
  && claim "Read \xc2\xa7 92.107 first."
  && claim "A survey found the same."
  && (not (claim "They stand there studying the drawer."))
  && not (claim "The cleaning cost $150.")

(* Text of claim words, look-alikes and phrases in any case, with non-ASCII letters among them. *)
let%fixture claimish () =
  QCheck2.Gen.(
    map (String.concat " ")
      (list_size (int_range 0 12)
         (oneof_list
            [
              "Study";
              "STUDIES";
              "studying";
              "Prozent";
              "percent.";
              "Forscher,";
              "umfrage";
              "%";
              "\xc2\xa7";
              "According";
              "to";
              "laut";
              "einer";
              "Straße";
              "ÜMFRAGE";
              "surveyß";
              "the";
              "researchers'";
              "statistik";
              "x";
            ])))

let%prop "claim answers as it did when every word was split off and lowercased" =
  Fennec_hunt_prop.forall ~count:500 (claimish ()) (fun text ->
      let before =
        let low = String.lowercase_ascii text in
        Text.contains text "%" || Text.contains text "\xc2\xa7"
        || List.exists
             (fun w -> List.mem w claim_words)
             (List.map String.lowercase_ascii (S.words text))
        || List.exists (Text.contains low) [ "according to"; "laut einer" ]
      in
      claim text = before)

let%prop "the first plan run found is the one every run joined would find" =
  let gen = QCheck2.Gen.(list_size (int_range 0 30) (oneof_list [ "a"; "b"; "c"; "d"; "e" ])) in
  Fennec_hunt_prop.forall ~count:500
    QCheck2.Gen.(pair (list_size (int_range 0 6) gen) gen)
    (fun (plan, ws) ->
      let n = 3 in
      let grams_tbl = Words.create 16 and vocab = Words.create 16 in
      List.iter
        (fun p ->
          List.iter (fun w -> Words.replace vocab w ()) p;
          List.iter (fun g -> Words.replace grams_tbl g ()) (grams n p))
        plan;
      first_gram n ~vocab ~grams:grams_tbl ws = List.find_opt (Words.mem grams_tbl) (grams n ws))

let%test "a paragraph with a link or a footnote reference is sourced" =
  sourced "As [the state guide](https://example.org/x) says, 30 % keep it."
  && sourced "Most keep it.[^3]"
  && not (sourced "Most keep it.")

let%test "research IDs in the text are found by line; look-alikes are not" =
  List.map fst (ids "# One\n\nMost keep it (V012).\n\n[^1]: See P003.") = [ 3; 5 ]
  && ids "A V8 engine, the P90 model, VP0 and DV012 stay." = []

(* A model that reads only the habits of current models, as copy.machine's own test does: flags
   prose full of them and nothing else, whatever the fitted model would say. *)
let%fixture habits_model () =
  let names = Lfm_lang.Machine.names in
  let n = Array.length names in
  let w = Array.init n (fun i -> if names.(i) = "habits" then 2. else 0.) in
  let zero = Array.make n 0. and one = Array.make n 1. in
  let base =
    {
      Lfm_lang.Machine_model.mean = zero;
      scale = one;
      human = zero;
      threshold = [| 2.2; 2.2 |];
      document = None;
      refine = [| None; None |];
    }
  in
  {
    Lfm_lang.Machine_model.features = names;
    full = [| { weights = w; bias = -3. }; { weights = zero; bias = -9. } |];
    agnostic = [| { weights = zero; bias = -9. }; { weights = zero; bias = -9. } |];
    langs = [ ("en", base); ("other", base) ];
  }

let%test "copy.machine: a generated chapter is flagged at its passage with the slop command" =
  let para i =
    Printf.sprintf
      "We tested the oven on day %d and it ran hot again. The bread came out dark, so we lowered \
       it by ten degrees. Nobody liked the crust. Next time we try the stone."
      i
  in
  let body extra = "# One\n\n" ^ String.concat "\n\n" (List.init 9 para) ^ extra ^ "\n" in
  let row n =
    {
      Plan.n;
      title = "One";
      change = "";
      resists = "";
      on_stage = [];
      words = 200;
      file = "";
      status = Plan.Draft;
      line = 1;
    }
  in
  let text n source = { row = row n; path = Printf.sprintf "book/chapters/%02d.md" n; source } in
  let generated =
    body "\n\nLet's dive in: we leverage seamless, robust and pivotal tools to unlock it."
  in
  let chapters =
    List.map (fun t -> (t, P.of_markdown t.source)) [ text 1 generated; text 2 (body "") ]
  in
  match machine ~model:(Some (habits_model ())) ~lang:"en" chapters with
  | [ d ] -> (
      Rule_id.to_string d.rule = "copy.machine"
      && Text.contains d.fix "lfm tools slop"
      &&
      match d.location with
      | Some { file; at = Some p; _ } -> Text.contains file "01.md" && p.line = 21
      | _ -> false)
  | _ -> false

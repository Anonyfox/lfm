(* lfm tools read (rewrite/storytelling.md): the reader model's verdicts on prose, with the passages
   that carry them. *)
open Lfm_base
module R = Lfm_lang.Reader
module C = Lfm_lang.Cohesion

let label = function
  | "echo" -> "echo"
  | "speed" -> "pace"
  | "contrast" -> "contrast"
  | "temporal" -> "time signposts"
  | "words_per_sentence" -> "sentence length"
  | "restating" -> "restating"
  | "arousal" -> "intensity"
  | "valence_swing" -> "mood swing"
  | "valence" -> "mood"
  | "concreteness" -> "concreteness"
  | n -> n

(* How a value reads, in the unit people know. *)
let shown name v =
  match name with
  | "echo" -> Printf.sprintf "%.1f%%" (v *. 100.)
  | "speed" -> Printf.sprintf "%.2f" v
  | "words_per_sentence" -> Printf.sprintf "%.1f words" v
  | "arousal" | "valence" | "valence_swing" | "concreteness" -> Printf.sprintf "%.2f" v
  | _ -> Printf.sprintf "%.1f per 1,000 words" v

(* A human range, its unit said once: "8.3 to 22.7 per 1,000 words". *)
let range name lo hi =
  match name with
  | "echo" -> Printf.sprintf "%.1f to %.1f%%" (lo *. 100.) (hi *. 100.)
  | "speed" -> Printf.sprintf "%.2f to %.2f" lo hi
  | "words_per_sentence" -> Printf.sprintf "%.1f to %.1f words" lo hi
  | "arousal" | "valence" | "valence_swing" | "concreteness" -> Printf.sprintf "%.2f to %.2f" lo hi
  | _ -> Printf.sprintf "%.1f to %.1f per 1,000 words" lo hi

let message kind (m : R.measure) =
  let lo, mid, hi = m.band in
  let human =
    Printf.sprintf "human %s: %s, typically %s"
      (match kind with R.Fiction -> "fiction" | R.Prose -> "prose")
      (range m.name lo hi) (shown m.name mid)
  in
  match (m.name, m.verdict) with
  | "echo", _ ->
      Printf.sprintf
        "Things keep getting new names: %s of content words pick up a word from just before (%s)."
        (shown m.name m.value) human
  | "speed", _ ->
      Printf.sprintf "The story stays in place: its passages move %s apart in meaning (%s)."
        (shown m.name m.value) human
  | "contrast", _ ->
      Printf.sprintf "Little stands against anything: contrast words at %s (%s)."
        (shown m.name m.value) human
  | "temporal", _ ->
      Printf.sprintf "Time is signposted again and again: time words at %s (%s)."
        (shown m.name m.value) human
  | "words_per_sentence", R.Low ->
      Printf.sprintf "Sentences are short throughout: %s on average (%s)." (shown m.name m.value)
        human
  | "words_per_sentence", _ ->
      Printf.sprintf "Sentences run long throughout: %s on average (%s)." (shown m.name m.value)
        human
  | "restating", _ ->
      Printf.sprintf "The text restates itself: phrases like \"in other words\" at %s (%s)."
        (shown m.name m.value) human
  | "arousal", _ ->
      Printf.sprintf
        "The words stay calm: their emotional intensity averages %s on a 1 to 9 scale (%s)."
        (shown m.name m.value) human
  | "valence_swing", _ ->
      Printf.sprintf
        "The mood hardly moves: from passage to passage it shifts by %s on a 1 to 9 scale (%s)."
        (shown m.name m.value) human
  | n, _ -> n

let fix (m : R.measure) =
  match (m.name, m.verdict) with
  | "echo", _ ->
      "Name each person, place and thing by one word and keep it, and let a sentence pick up a \
       word of the one before; a new word for the same thing reads as a new thing. Redraft the \
       passage named here first."
  | "speed", _ ->
      "Passages around the one named here say much the same: compress what repeats and bring the \
       next change sooner. Redraft the scenes; do not add words to vary them."
  | "contrast", _ ->
      "Let something resist: a refusal, a cost, a want that pulls the other way. Write the \
       resistance into the scenes; more \"but\"s do not count."
  | "temporal", _ ->
      "Start scenes inside the moment and let the order of events carry time; keep a time word \
       where the reader would otherwise get lost."
  | "words_per_sentence", R.Low ->
      "Let thoughts that belong together share a sentence; keep short sentences for the turns."
  | "words_per_sentence", _ -> "Split sentences that carry more than one turn."
  | "restating", _ -> "Say it once, at its best; cut the sentence that says it again."
  | "arousal", _ ->
      "Stay in the moments that cost something (fear, desire, anger, danger) and give them their \
       full length; summarise the routine around them instead of the other way round."
  | "valence_swing", _ ->
      "Let things go wrong as well as right: a setback after a gain, a loss inside a good scene. \
       Stories readers finish swing; this one keeps one temperature."
  | _ -> ""

(* The passage that carries a measure most: the least echo, or the smallest step. *)
let worst name (t : C.t) =
  let ps = List.filter (fun (p : C.passage) -> p.words >= 150) t.passages in
  match name with
  | "echo" -> (
      match
        List.sort
          (fun (a : C.passage) (b : C.passage) ->
            compare
              (float_of_int a.echoes /. float_of_int (max 1 a.content))
              (float_of_int b.echoes /. float_of_int (max 1 b.content)))
          ps
      with
      | p :: _ -> Some p.first
      | [] -> None)
  | "speed" -> (
      match
        List.sort compare
          (List.filter_map (fun (p : C.passage) -> Option.map (fun s -> (s, p.first)) p.step) ps)
      with
      | (_, first) :: _ -> Some first
      | [] -> None)
  | "arousal" -> (
      match
        List.sort compare
          (List.filter_map
             (fun (p : C.passage) ->
               if p.rated >= 30 then
                 Option.map
                   (fun a -> (a, p.first))
                   (List.assoc_opt Lfm_lang.Norms.Arousal p.ratings)
               else None)
             ps)
      with
      | (_, first) :: _ -> Some first
      | [] -> None)
  | _ -> None

let run ?(par = Lfm_par.sequential) ?lang ~kind inputs =
  let t0 = Unix.gettimeofday () in
  let texts, errors = Input.texts inputs in
  let docs = List.map (Texts.read ?lang) texts in
  let per =
    Lfm_par.map ~heavy:true par
      (fun (d : Texts.doc) ->
        let t = C.measure ~lang:d.lang (Array.to_list (Array.map fst d.blocks)) in
        (d, t, R.read ~lang:d.lang ~kind t))
      docs
  in
  let line_of (d : Texts.doc) k =
    if k >= 0 && k < Array.length d.blocks then snd d.blocks.(k) else 0
  in
  let flagged (_, _, ms) = R.warned kind ms in
  let findings =
    errors
    @ List.concat_map
        (fun (((d : Texts.doc), t, _) as x) ->
          List.map
            (fun (m : R.measure) ->
              let at =
                match worst m.name t with
                | Some k -> Diagnostic.file ~line:(line_of d k) d.name
                | None -> Diagnostic.file d.name
              in
              Rule.report Tool_rules.read ~at (message kind m) ~fix:(fix m))
            (flagged x))
        per
  in
  let one = match per with [ _ ] -> true | _ -> false in
  let body =
    List.concat_map
      (fun ((d : Texts.doc), (t : C.t), ms) ->
        let name = if one then "" else d.name ^ "  " in
        if t.words < R.min_words then
          [
            Printf.sprintf "%stoo short to read for pace · %s · %s (it needs %s)" name d.lang
              (Slop.thousands t.words ^ " words")
              (Slop.thousands R.min_words);
          ]
        else if ms = [] then
          [
            Printf.sprintf "%sno human range for %s in %s yet · %s words" name
              (match kind with R.Fiction -> "fiction" | R.Prose -> "prose")
              d.lang (Slop.thousands t.words);
          ]
        else
          (name ^ Printf.sprintf "%s · %s words" d.lang (Slop.thousands t.words))
          :: List.map
               (fun (m : R.measure) ->
                 let lo, _, hi = m.band in
                 Printf.sprintf "  %-16s %-22s human %s%s" (label m.name) (shown m.name m.value)
                   (range m.name lo hi)
                   (match m.verdict with
                   | R.Low -> "  · low"
                   | R.High -> "  · high"
                   | R.Within -> ""))
               ms)
      per
  in
  (* The arc across texts read in order, as a book's chapters: where the mood is lowest and highest
     (each text's mean, smoothed over its neighbours) and how much it moves from text to text. Shown,
     never judged: where a low point belongs depends on the story's plan and genre. *)
  let arc =
    let moods =
      List.filter_map
        (fun ((d : Texts.doc), _, ms) ->
          List.find_map
            (fun (m : R.measure) -> if m.name = "valence" then Some (d, m.value) else None)
            ms)
        per
    in
    if kind <> R.Fiction || List.length moods < 8 then None
    else
      let a = Array.of_list moods in
      let n = Array.length a in
      let smooth i =
        let lo = max 0 (i - 1) and hi = min (n - 1) (i + 1) in
        let s = ref 0. in
        for j = lo to hi do
          s := !s +. snd a.(j)
        done;
        !s /. float_of_int (hi - lo + 1)
      in
      let sm = Array.init n smooth in
      let pick better =
        let k = ref 0 in
        Array.iteri (fun i v -> if better v sm.(!k) then k := i) sm;
        !k
      in
      let low = pick ( < ) and high = pick ( > ) in
      let steps = List.init (n - 1) (fun i -> snd a.(i + 1) -. snd a.(i)) in
      let m = List.fold_left ( +. ) 0. steps /. float_of_int (n - 1) in
      let swing =
        sqrt (List.fold_left (fun acc x -> acc +. ((x -. m) ** 2.)) 0. steps /. float_of_int (n - 1))
      in
      Some (n, low, high, swing, (fst a.(low)).Texts.name, (fst a.(high)).Texts.name)
  in
  let body =
    body
    @
    match arc with
    | None -> []
    | Some (n, low, high, swing, low_name, high_name) ->
        let pct i = 100 * i / max 1 (n - 1) in
        [
          Printf.sprintf
            "arc across %d texts in order: mood lowest at %d (%d%%, %s), highest at %d (%d%%, %s); \
             text to text it moves %.2f (16 human novels: 0.05 to 0.13)"
            n (low + 1) (pct low) (Filename.basename low_name) (high + 1) (pct high)
            (Filename.basename high_name) swing;
        ]
  in
  let n_flagged = List.length (List.filter (fun x -> flagged x <> []) per) in
  let headline =
    Printf.sprintf "read %s in %.0f ms"
      (if one then match per with [ (d, _, _) ] -> d.name | _ -> ""
       else Printf.sprintf "%d texts" (List.length per))
      ((Unix.gettimeofday () -. t0) *. 1000.)
  in
  let next =
    if errors <> [] && per = [] then "give lfm tools read Markdown, text or HTML files, a URL, or -"
    else if n_flagged > 0 then "redraft the named passages, then read again"
    else "nothing stands out against human text"
  in
  let data =
    (match arc with
      | None -> []
      | Some (n, low, high, swing, _, _) ->
          [
            ( "arc",
              `Assoc
                [
                  ("texts", `Int n);
                  ("lowest", `Int (low + 1));
                  ("highest", `Int (high + 1));
                  ("swing", `Float swing);
                ] );
          ])
    @ [
        ( "texts",
          `List
            (List.map
               (fun ((d : Texts.doc), (t : C.t), ms) ->
                 `Assoc
                   [
                     ("name", `String d.name);
                     ("language", `String d.lang);
                     ("words", `Int t.words);
                     ( "measures",
                       `List
                         (List.map
                            (fun (m : R.measure) ->
                              let lo, mid, hi = m.band in
                              `Assoc
                                [
                                  ("name", `String m.name);
                                  ("value", `Float m.value);
                                  ("human", `List [ `Float lo; `Float mid; `Float hi ]);
                                  ( "verdict",
                                    `String
                                      (match m.verdict with
                                      | R.Low -> "low"
                                      | R.High -> "high"
                                      | R.Within -> "within") );
                                ])
                            ms) );
                   ])
               per) );
      ]
  in
  Tool.make ~body (Report.make "tools read" ~headline ~findings ~data ~next)

(* ── Tests ── *)

let%fixture in_dir files f =
  Lfm_testkit.with_temp_dir "lfm-tools-read" (fun dir ->
      List.iter
        (fun (name, body) ->
          Out_channel.with_open_bin (Filename.concat dir name) (fun oc -> output_string oc body))
        files;
      f (fun name -> Filename.concat dir name))

(* A flat story: short sentences, time in every one, the same few things renamed, nothing against
   anything. *)
let%fixture flat () =
  String.concat "\n\n"
    (List.init 60 (fun i ->
         Printf.sprintf
           "Am Montag ging Marie ins Büro. Danach setzte sie sich an den Schreibtisch. Später \
            öffnete die Kollegin das Fenster. Dann trank die Frau ihren Kaffee. Am Abend fuhr die \
            Angestellte nach Hause, Tag %d."
           i))

let%test
    "a flat story warns at its passages; Fontane stays quiet; a note is too short [budget 300ms: \
     two languages' vectors decoded]" =
  let fontane = In_channel.with_open_bin "testdata/effi-briest.md" In_channel.input_all in
  in_dir
    [ ("flat.md", flat ()); ("effi.md", fontane); ("note.md", "Bin am Dienstag zurück.") ]
    (fun path ->
      let t =
        run ~lang:"de" ~kind:Lfm_lang.Reader.Fiction
          [ path "flat.md"; path "effi.md"; path "note.md" ]
      in
      let on name =
        List.filter
          (fun (d : Diagnostic.t) ->
            match d.location with Some l -> Filename.basename l.file = name | None -> false)
          t.report.findings
      in
      List.length (on "flat.md") >= 2
      && List.for_all
           (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "tools.read")
           (on "flat.md")
      && on "effi.md" = []
      && on "note.md" = []
      && List.exists (fun l -> Text.contains l "too short to read for pace") t.body)

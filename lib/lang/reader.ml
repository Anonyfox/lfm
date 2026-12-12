type kind = Fiction | Prose

let kind_of_string = function
  | "fiction" | "story" -> Some Fiction
  | "prose" | "copy" | "nonfiction" -> Some Prose
  | _ -> None

let kind_name = function Fiction -> "fiction" | Prose -> "prose"

type verdict = Low | Within | High

type measure = {
  name : string;
  value : float;
  band : float * float * float;
  judged : bool;
  verdict : verdict;
}

let min_words = 1000

(* Judged measures out of range together before a warning. Validated by leaving out whole books
   (storytelling.md §7.2): 2 to 3 % of human chapters. *)
let needed = 2

(* Each measure and, per kind, the direction that harms reading or [`Shown]. Judged only what held
   out (storytelling.md §7.2): fiction's intensity, contrast, mood swing, pace, time signposts,
   restating and short sentences. Echo flagged 16 % of held-out human German chapters, and prose has
   no held-out test yet: shown. *)
let measures =
  [
    ("arousal", `Low, `Shown);
    ("contrast", `Low, `Shown);
    ("valence_swing", `Low, `Shown);
    ("speed", `Low, `Shown);
    ("temporal", `High, `Shown);
    ("restating", `High, `Shown);
    ("words_per_sentence", `Low, `Shown);
    ("echo", `Shown, `Shown);
    ("valence", `Shown, `Shown);
    ("concreteness", `Shown, `Shown);
  ]

let direction kind (_, fiction, prose) = match kind with Fiction -> fiction | Prose -> prose

let band kind lang name =
  List.find_map
    (fun (k, l, m, b) -> if k = kind_name kind && l = lang && m = name then Some b else None)
    Reader_bands.bands

(* A rating's curve over the passages with 30 rated words or more. *)
let curve sc (t : Cohesion.t) =
  List.filter_map
    (fun (p : Cohesion.passage) -> if p.rated >= 30 then List.assoc_opt sc p.ratings else None)
    t.passages

let mean = function
  | [] -> None
  | l -> Some (List.fold_left ( +. ) 0. l /. float_of_int (List.length l))

(* How much a curve moves from passage to passage: the spread of its steps (Berger, Kim and Meyer
   2021). *)
let volatility l =
  let rec steps = function a :: (b :: _ as r) -> (b -. a) :: steps r | _ -> [] in
  match steps l with
  | [] | [ _ ] -> None
  | d ->
      Option.map
        (fun m ->
          sqrt
            (List.fold_left (fun a x -> a +. ((x -. m) ** 2.)) 0. d /. float_of_int (List.length d)))
        (mean d)

let value (t : Cohesion.t) name =
  let per1k n = 1000. *. float_of_int n /. float_of_int (max 1 t.words) in
  match name with
  | "echo" -> Some (float_of_int t.echoes /. float_of_int (max 1 t.content))
  | "speed" -> mean (List.filter_map (fun (p : Cohesion.passage) -> p.step) t.passages)
  | "contrast" -> Some (per1k (List.assoc Classes.Contrast t.connectives))
  | "temporal" -> Some (per1k (List.assoc Classes.Temporal t.connectives))
  | "restating" -> Some (per1k t.restating)
  | "words_per_sentence" -> Some (float_of_int t.words /. float_of_int (max 1 t.sentences))
  | "valence" -> mean (curve Norms.Valence t)
  | "valence_swing" -> volatility (curve Norms.Valence t)
  | "arousal" -> mean (curve Norms.Arousal t)
  | "concreteness" -> mean (curve Norms.Concreteness t)
  | _ -> None

let read ~lang ~kind (t : Cohesion.t) =
  if t.words < min_words then []
  else
    List.filter_map
      (fun ((name, _, _) as m) ->
        match (band kind lang name, value t name) with
        | Some ((lo, _, hi) as b), Some v ->
            let dir = direction kind m in
            let verdict =
              match dir with
              | `Low when v < lo -> Low
              | `High when v > hi -> High
              | `Low | `High | `Shown -> Within
            in
            Some { name; value = v; band = b; judged = dir <> `Shown; verdict }
        | _ -> None)
      measures

let warned ms =
  let out = List.filter (fun m -> m.verdict <> Within) ms in
  if List.length out >= needed then out else []

(* ── Tests ── *)

let%test "every kind and language with samples has all its measures' ranges" =
  List.for_all
    (fun (k, lang, _) ->
      let kind = Option.get (kind_of_string k) in
      List.for_all (fun (name, _, _) -> band kind lang name <> None) measures)
    Reader_bands.samples

let%test "short texts are not judged; a long flat text is" =
  let para = "Dann ging sie nach Hause. Später, am nächsten Morgen, ging sie sofort ins Büro." in
  let short = Cohesion.measure ~lang:"de" [ para ] in
  let long = Cohesion.measure ~lang:"de" (List.init 120 (fun _ -> para)) in
  read ~lang:"de" ~kind:Fiction short = []
  && List.exists
       (fun m -> m.name = "temporal" && m.verdict = High)
       (read ~lang:"de" ~kind:Fiction long)

let%test "one measure out is shown, not warned; two are; prose judges nothing yet" =
  let m name verdict = { name; value = 0.; band = (0., 0., 0.); judged = true; verdict } in
  warned [ m "arousal" Low; m "speed" Within ] = []
  && List.length (warned [ m "arousal" Low; m "speed" Low; m "contrast" Within ]) = 2
  && List.for_all (fun m -> direction Prose m = `Shown) measures

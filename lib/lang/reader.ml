type kind = Fiction | Prose

let kind_of_string = function
  | "fiction" | "story" -> Some Fiction
  | "prose" | "copy" | "nonfiction" -> Some Prose
  | _ -> None

let kind_name = function Fiction -> "fiction" | Prose -> "prose"

type verdict = Low | Within | High
type measure = { name : string; value : float; band : float * float * float; verdict : verdict }

let min_words = 1000

(* Which direction is the defect, per kind: what the probe validated (storytelling.md §7.1). *)
let checked = function
  | Fiction ->
      [
        ("echo", `Low);
        ("speed", `Low);
        ("contrast", `Low);
        ("temporal", `High);
        ("words_per_sentence", `Both);
        ("restating", `High);
      ]
  | Prose -> [ ("echo", `Low); ("words_per_sentence", `Both); ("restating", `High) ]

let band kind lang name =
  List.find_map
    (fun (k, l, m, b) -> if k = kind_name kind && l = lang && m = name then Some b else None)
    Reader_bands.bands

let has_bands kind lang = band kind lang "echo" <> None

let value (t : Cohesion.t) name =
  let per1k n = 1000. *. float_of_int n /. float_of_int (max 1 t.words) in
  match name with
  | "echo" -> Some (float_of_int t.echoes /. float_of_int (max 1 t.content))
  | "speed" -> (
      match List.filter_map (fun (p : Cohesion.passage) -> p.step) t.passages with
      | [] -> None
      | l -> Some (List.fold_left ( +. ) 0. l /. float_of_int (List.length l)))
  | "contrast" -> Some (per1k (List.assoc Classes.Contrast t.connectives))
  | "temporal" -> Some (per1k (List.assoc Classes.Temporal t.connectives))
  | "restating" -> Some (per1k t.restating)
  | "words_per_sentence" -> Some (float_of_int t.words /. float_of_int (max 1 t.sentences))
  | _ -> None

let read ~lang ~kind (t : Cohesion.t) =
  if t.words < min_words then []
  else
    List.filter_map
      (fun (name, dir) ->
        match (band kind lang name, value t name) with
        | Some ((lo, _, hi) as b), Some v ->
            let verdict =
              match dir with
              | (`Low | `Both) when v < lo -> Low
              | (`High | `Both) when v > hi -> High
              | _ -> Within
            in
            Some { name; value = v; band = b; verdict }
        | _ -> None)
      (checked kind)

(* ── Tests ── *)

let%test "every kind and language with samples has all its measures' ranges" =
  List.for_all
    (fun (k, lang, _) ->
      let kind = Option.get (kind_of_string k) in
      List.for_all (fun (m, _) -> band kind lang m <> None) (checked kind))
    Reader_bands.samples

let%test "short texts are not judged; a long flat text is" =
  let para = "Dann ging sie nach Hause. Später, am nächsten Morgen, ging sie sofort ins Büro." in
  let short = Cohesion.measure ~lang:"de" [ para ] in
  let long = Cohesion.measure ~lang:"de" (List.init 120 (fun _ -> para)) in
  read ~lang:"de" ~kind:Fiction short = []
  && List.exists
       (fun m -> m.name = "temporal" && m.verdict = High)
       (read ~lang:"de" ~kind:Fiction long)

let warned ms =
  match List.filter (fun m -> m.verdict <> Within) ms with _ :: _ :: _ as out -> out | _ -> []

let%test "one measure out is shown, not warned; two are warned" =
  let m name verdict = { name; value = 0.; band = (0., 0., 0.); verdict } in
  warned [ m "echo" Low; m "speed" Within ] = []
  && List.length (warned [ m "echo" Low; m "speed" Low; m "contrast" Within ]) = 2

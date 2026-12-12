type scale = Valence | Arousal | Dominance | Concreteness | Imageability | Perceptual

let scales = [ Valence; Arousal; Dominance; Concreteness; Imageability; Perceptual ]

let name = function
  | Valence -> "valence"
  | Arousal -> "arousal"
  | Dominance -> "dominance"
  | Concreteness -> "concreteness"
  | Imageability -> "imageability"
  | Perceptual -> "perceptual"

let attribution =
  "word ratings: fitted on the Glasgow Norms (Scott, Keitel, Becirspahic, Yao and Sereno 2019) and \
   the Lancaster Sensorimotor Norms (Lynott, Connell, Brysbaert, Brand and Carney 2020), CC BY 4.0 \
   https://creativecommons.org/licenses/by/4.0/, as weights on the word vectors by lfm"

let entry s =
  match List.find_opt (fun (n, _, _, _) -> n = name s) Norms_weights.scales with
  | Some e -> e
  | None -> failwith ("norms: no weights for " ^ name s)

let of_sum s sum n =
  let _, _, _, w = entry s in
  let d = Array.length sum in
  let acc = ref 0. in
  for i = 0 to d - 1 do
    acc := !acc +. (w.(i) *. sum.(i))
  done;
  (!acc /. float_of_int (max 1 n)) +. w.(d)

(* One word's predicted rating; [None] without a vector. *)
let%fixture word ~lang s w =
  Option.map
    (fun i ->
      let acc = Array.make Vectors.dim 0. in
      Vectors.add ~lang acc i 1.;
      of_sum s acc 1)
    (Vectors.index ~lang (Freq.normalise w))

(* ── Tests ── *)

let%test "fear is unpleasant and love pleasant in any language; a table is concrete, an idea not" =
  let v lang w s = Option.get (word ~lang s w) in
  v "de" "Angst" Valence < 3.5
  && v "de" "Liebe" Valence > 6.
  && v "en" "fear" Valence < v "en" "love" Valence
  && v "de" "Tisch" Concreteness > v "de" "Idee" Concreteness +. 1.
  && v "fr" "table" Concreteness > v "fr" "idée" Concreteness

let%test "every scale has weights for every vector dimension and a fit of r 0.5 or more" =
  List.for_all
    (fun s ->
      let _, _, r, w = entry s in
      Array.length w = Vectors.dim + 1 && r >= 0.5)
    scales

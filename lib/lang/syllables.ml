open Lfm_base

let cps s = Array.to_list (Utf8.code_points s)
let set s = cps s

type rule =
  | Units of int list list * int list  (** Diphthongs (longest first), then single vowels. *)
  | Runs of int list  (** Maximal runs of these vowels. *)

let units ds singles =
  let ds = List.map cps ds in
  Units (List.sort (fun a b -> compare (List.length b) (List.length a)) ds, set singles)

let rules =
  [
    ("de", units [ "ei"; "ie"; "eu"; "äu"; "au"; "aa"; "ee"; "oo" ] "aeiouyäöü");
    ("fr", units [ "eau"; "au"; "ai"; "ei"; "oi"; "ou"; "eu"; "œu" ] "aeiouyàâäéèêëîïôöùûüÿœ");
    ( "nl",
      units [ "aa"; "ee"; "oo"; "uu"; "ie"; "oe"; "ui"; "ei"; "ij"; "eu"; "ou"; "au" ] "aeiouyëéèïö"
    );
    ("pl", units [ "ia"; "ie"; "io"; "iu"; "ią"; "ię" ] "aeiouyąęó");
    ("en", Runs (set "aeiouy"));
    ("es", Runs (set "aeiouáéíóúü"));
    ("it", Runs (set "aeiouàèéìòù"));
    ("pt", Runs (set "aeiouáéíóúâêôãõ"));
  ]

let other = Runs (set "aeiouyàáâãäåèéêëìíîïòóôõöùúûüýÿæœąęó")

let rec prefix p l =
  match (p, l) with [], _ -> true | x :: p', y :: l' -> x = y && prefix p' l' | _ -> false

let rec drop n l = if n = 0 then l else match l with [] -> [] | _ :: t -> drop (n - 1) t

let count ~lang w =
  let lw = Utf8.lowercase w in
  let s = cps lw in
  let n =
    match Option.value (List.assoc_opt lang rules) ~default:other with
    | Runs vs ->
        let rec go inside n = function
          | [] -> n
          | c :: rest ->
              let v = List.mem c vs in
              go v (if v && not inside then n + 1 else n) rest
        in
        go false 0 s
    | Units (ds, vs) ->
        let rec go n = function
          | [] -> n
          | l -> (
              match List.find_opt (fun d -> prefix d l) ds with
              | Some d -> go (n + 1) (drop (List.length d) l)
              | None -> go (if List.mem (List.hd l) vs then n + 1 else n) (List.tl l))
        in
        go 0 s
  in
  let n =
    if
      lang = "en" && n > 1 && String.ends_with ~suffix:"e" lw
      && not (String.ends_with ~suffix:"le" lw)
    then n - 1
    else n
  in
  max 1 n

(* ── Tests ── *)

let%test "vowel units in German, runs and the silent e in English" =
  count ~lang:"de" "Bauer" = 2
  && count ~lang:"de" "Schädlingsbekämpfer" = 5
  && count ~lang:"de" "Zeit" = 1
  && count ~lang:"en" "make" = 1
  && count ~lang:"en" "table" = 2
  && count ~lang:"en" "beautiful" = 3
  && count ~lang:"en" "rhythm" = 1
  && count ~lang:"fr" "beauté" = 2
  && count ~lang:"nl" "tijd" = 1
  && count ~lang:"es" "casa" = 2
  && count ~lang:"xx" "banana" = 3
  && count ~lang:"en" "" = 1

type token = Lit of int | Any | Star
type t = token array

let has_wildcards s = String.contains s '*' || String.contains s '?'
let fold_cps s = Array.map Lfm_base.Utf8.lower_cp (Lfm_base.Utf8.code_points s)

let compile s =
  let cps = fold_cps s in
  let n = Array.length cps in
  let out = ref [] in
  let i = ref 0 in
  while !i < n do
    (match cps.(!i) with
    | 0x7E (* ~ *) ->
        (* The next character as it is; a final ~ stands for nothing. *)
        if !i + 1 < n then (
          incr i;
          out := Lit cps.(!i) :: !out)
    | 0x2A -> out := Star :: !out
    | 0x3F -> out := Any :: !out
    | c -> out := Lit c :: !out);
    incr i
  done;
  Array.of_list (List.rev !out)

(* A simulation of the pattern's automaton: state k means k tokens matched. Each live state holds the
   earliest text position a match through it started at ([none] when dead). *)
let none = max_int

let close p starts =
  let m = Array.length p in
  for k = 0 to m - 1 do
    if p.(k) = Star && starts.(k) < starts.(k + 1) then starts.(k + 1) <- starts.(k)
  done

let step p starts c =
  let m = Array.length p in
  let next = Array.make (m + 1) none in
  for k = 0 to m - 1 do
    let s = starts.(k) in
    if s <> none then
      match p.(k) with
      | Star -> if s < next.(k) then next.(k) <- s
      | Any -> if s < next.(k + 1) then next.(k + 1) <- s
      | Lit l -> if l = c && s < next.(k + 1) then next.(k + 1) <- s
  done;
  next

let run p text ~anywhere =
  let cps = fold_cps text in
  let n = Array.length cps and m = Array.length p in
  let starts = ref (Array.make (m + 1) none) in
  let best = ref none in
  let i = ref 0 in
  let continue = ref true in
  while !continue do
    if (anywhere || !i = 0) && !starts.(0) > !i then !starts.(0) <- !i;
    close p !starts;
    if !starts.(m) < !best && (anywhere || !i = n) then best := !starts.(m);
    (* Once no live state started before the best match, none can beat it. *)
    if !i >= n || (!best <> none && Array.for_all (fun s -> s >= !best) !starts) then
      continue := false
    else (
      starts := step p !starts cps.(!i);
      incr i)
  done;
  if !best = none then None else Some !best

let matches p text = run p text ~anywhere:false = Some 0
let search p text = run p text ~anywhere:true

let%test "whole-text matching, case-insensitive, by character" =
  let m p s = matches (compile p) s in
  m "Fo*" "food" && m "ÄPF?L" "äpfel" && m "*" "" && m "a*b*c" "aXXbYYc"
  && (not (m "a?" "a"))
  && m "~?" "?"
  && (not (m "~?" "x"))
  && m "a~*" "a*"
  && (not (m "a~*" "ab"))
  && m "" ""
  && not (m "" "x")

let%test "search finds the leftmost start" =
  let s p t = search (compile p) t in
  s "ö?e" "Größe" = Some 2
  && s "~?" "a?b" = Some 1
  && s "ge*" "Budget" = Some 3
  && s "x" "abc" = None
  && s "" "abc" = Some 0
  && s "b*d" "abcbd" = Some 1
  && s "*" "" = Some 0

let%fixture naive p t =
  (* Backtracking over the tokens, for comparison. *)
  let p = compile p and t = fold_cps t in
  let rec go i j =
    if i = Array.length p then j = Array.length t
    else
      match p.(i) with
      | Star -> go (i + 1) j || (j < Array.length t && go i (j + 1))
      | Any -> j < Array.length t && go (i + 1) (j + 1)
      | Lit c -> j < Array.length t && t.(j) = c && go (i + 1) (j + 1)
  in
  go 0 0

let%prop "matching agrees with backtracking [budget 100ms: 300 pairs]" =
  let piece = Fennec_hunt_prop.Gen.oneof_list [ "a"; "b"; "*"; "?"; "~"; "A"; "ä" ] in
  let str = Fennec_hunt_prop.Gen.(map (String.concat "") (list_size (int_range 0 6) piece)) in
  Fennec_hunt_prop.forall ~count:300
    Fennec_hunt_prop.Gen.(pair str (map (String.concat "") (list_size (int_range 0 6) piece)))
    (fun (p, t) -> matches (compile p) t = naive p t)

let%test "a pathological pattern stays linear" =
  let t = String.make 5000 'a' in
  matches (compile (String.concat "" (List.init 50 (fun _ -> "*a")) ^ "b")) t = false

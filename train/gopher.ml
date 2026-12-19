(* The quality and repetition filters of Gopher's MassiveText (Rae et al. 2021, "Scaling Language
   Models", appendix A1.1), for the web text of copy.machine's human corpus. A page fails when any
   rule does; the rules and limits are the paper's, not tuned on the corpus. The stop-word rule is
   left out: the paper's list is English only. Words are whitespace-separated, as in the paper. *)

let words text =
  List.filter (( <> ) "")
    (String.split_on_char ' ' (String.map (function '\n' | '\t' | '\r' -> ' ' | c -> c) text))

let has_letter w =
  let n = String.length w in
  let rec go i =
    i < n
    && match w.[i] with 'a' .. 'z' | 'A' .. 'Z' -> true | c -> Char.code c >= 0xc0 || go (i + 1)
  in
  go 0

let count p l = List.length (List.filter p l)
let share p l = match l with [] -> 0. | _ -> float (count p l) /. float (List.length l)
let chars l = List.fold_left (fun a s -> a + String.length s) 0 l

(* The text in duplicated items: how many items repeat an earlier one, and their characters. *)
let duplicated items =
  let seen = Hashtbl.create 64 in
  List.fold_left
    (fun (n, c) s ->
      if Hashtbl.mem seen s then (n + 1, c + String.length s)
      else (
        Hashtbl.replace seen s ();
        (n, c)))
    (0, 0) items

let ngrams n (ws : string array) =
  List.init
    (max 0 (Array.length ws - n + 1))
    (fun i -> String.concat " " (Array.to_list (Array.sub ws i n)))

(* The share of characters in the most frequent word n-gram, counted each time it occurs. *)
let top_ngram n ws total =
  let counts = Hashtbl.create 256 in
  List.iter
    (fun g -> Hashtbl.replace counts g (1 + Option.value ~default:0 (Hashtbl.find_opt counts g)))
    (ngrams n ws);
  let best =
    Hashtbl.fold
      (fun g c (bg, bc) -> if c > bc || (c = bc && g < bg) then (g, c) else (bg, bc))
      counts ("", 0)
  in
  match best with _, c when c < 2 -> 0. | g, c -> float (String.length g * c) /. float total

(* The share of characters inside word n-grams that occur more than once; overlaps count once. *)
let repeated_ngrams n (ws : string array) total =
  let len = Array.length ws in
  if len < n then 0.
  else
    let counts = Hashtbl.create 256 in
    let gs = Array.of_list (ngrams n ws) in
    Array.iter
      (fun g -> Hashtbl.replace counts g (1 + Option.value ~default:0 (Hashtbl.find_opt counts g)))
      gs;
    let covered = Array.make len false in
    Array.iteri
      (fun i g ->
        if Hashtbl.find counts g > 1 then
          for j = i to i + n - 1 do
            covered.(j) <- true
          done)
      gs;
    let c = ref 0 in
    Array.iteri (fun i w -> if covered.(i) then c := !c + String.length w) ws;
    float !c /. float total

type verdict = Keep | Drop of string

(* [lines]: the page's lines; [paragraphs]: its blocks (lines again for a page without blank lines). *)
let judge ~lines ~paragraphs =
  let text = String.concat "\n" lines in
  let ws = words text in
  let n = List.length ws in
  let total = max 1 (chars ws) in
  let wa = Array.of_list ws in
  let bullet l = let l = String.trim l in String.starts_with ~prefix:"•" l || String.starts_with ~prefix:"-" l || String.starts_with ~prefix:"*" l in
  let ellipsis l = let l = String.trim l in String.ends_with ~suffix:"..." l || String.ends_with ~suffix:"…" l in
  let symbols = count (fun w -> w = "#" || Lfm_base.Text.contains w "#" || Lfm_base.Text.contains w "..." || Lfm_base.Text.contains w "…") ws in
  let dl, dlc = duplicated lines and dp, dpc = duplicated paragraphs in
  let checks =
    [ (n < 50 || n > 100_000, "words outside 50 to 100,000");
      (let mean = float total /. float (max 1 n) in mean < 3. || mean > 10., "mean word length outside 3 to 10");
      (float symbols /. float (max 1 n) > 0.1, "more than 0.1 hash or ellipsis symbols per word");
      (share bullet lines > 0.9, "more than 90% of lines are bullets");
      (share ellipsis lines > 0.3, "more than 30% of lines end in an ellipsis");
      (share has_letter ws < 0.8, "fewer than 80% of words have a letter");
      (float dl /. float (max 1 (List.length lines)) > 0.3, "more than 30% duplicate lines");
      (float dp /. float (max 1 (List.length paragraphs)) > 0.3, "more than 30% duplicate paragraphs");
      (float dlc /. float (max 1 (chars lines)) > 0.2, "more than 20% of characters in duplicate lines");
      (float dpc /. float (max 1 (chars paragraphs)) > 0.2, "more than 20% of characters in duplicate paragraphs") ]
    @ List.map (fun (k, limit) -> (top_ngram k wa total > limit, Printf.sprintf "top %d-gram above %.2f" k limit)) [ (2, 0.20); (3, 0.18); (4, 0.16) ]
    @ List.map
        (fun (k, limit) -> (repeated_ngrams k wa total > limit, Printf.sprintf "repeated %d-grams above %.2f" k limit))
        [ (5, 0.15); (6, 0.14); (7, 0.13); (8, 0.12); (9, 0.11); (10, 0.10) ]
  in
  match List.find_opt fst checks with Some (_, why) -> Drop why | None -> Keep
[@@ocamlformat "disable"]

(* ── Tests ── *)

let%fixture prose =
  "The committee met on Tuesday to discuss the new library hours. After a long debate, members \
   agreed to open the reading room on Sunday mornings during the winter months. Several volunteers \
   offered to staff the desk, and the treasurer confirmed that heating costs would stay within the \
   budget approved last spring. A short survey will ask readers which hours suit them best."

let%test "ordinary prose is kept" = judge ~lines:[ prose ] ~paragraphs:[ prose ] = Keep

let%test "short, symbol-heavy, repeated and bullet pages are dropped" =
  let drop ~lines = match judge ~lines ~paragraphs:lines with Drop _ -> true | Keep -> false in
  drop ~lines:[ "Too short to be a page." ]
  && drop ~lines:(List.init 40 (fun i -> Printf.sprintf "# tag%d # more # tags" i))
  && drop
       ~lines:
         (prose
         :: List.init 5 (fun _ -> "Buy cheap shoes online today with free delivery to your door."))
  && drop
       ~lines:(List.init 30 (fun i -> Printf.sprintf "• item number %d in a long list of links" i))

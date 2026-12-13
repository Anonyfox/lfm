(* Sample text a buyer judges a template or deck by: stand-ins, shouting, emoji. *)

open Lfm_base

type issue = { message : string; hint : string }

let re_space = function ' ' | '\t' | '\n' | '\x0c' | '\r' -> true | _ -> false

(* RE2's \w. *)
let word_byte = function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false

(* \b[A-ZÄÖÜ]{3,}(?:\s+[A-ZÄÖÜ]{2,}){4,}\b, with RE2's ASCII word boundaries. *)
let shouts s =
  let n = String.length s in
  let cap i =
    if i >= n then 0
    else if s.[i] >= 'A' && s.[i] <= 'Z' then 1
    else if Text.at s i "\u{C4}" || Text.at s i "\u{D6}" || Text.at s i "\u{DC}" then 2
    else 0
  in
  let boundary i =
    let w j = j >= 0 && j < n && word_byte s.[j] in
    w (i - 1) <> w i
  in
  (* Runs of capitals: start, the byte offsets of their characters and the end. *)
  let runs = ref [] in
  let i = ref 0 in
  while !i < n do
    if cap !i > 0 then begin
      let st = !i in
      let pos = ref [] in
      while cap !i > 0 do
        pos := !i :: !pos;
        i := !i + cap !i
      done;
      runs := (st, Array.of_list (List.rev !pos), !i) :: !runs
    end
    else incr i
  done;
  let runs = Array.of_list (List.rev !runs) in
  let m = Array.length runs in
  let len k =
    let _, p, _ = runs.(k) in
    Array.length p
  in
  (* Whether only \s separates run k from run k+1. *)
  let joined k =
    k + 1 < m
    &&
    let _, _, e = runs.(k) and st, _, _ = runs.(k + 1) in
    st > e
    &&
    let ok = ref true in
    for j = e to st - 1 do
      if not (re_space s.[j]) then ok := false
    done;
    !ok
  in
  let has_start k =
    let _, p, _ = runs.(k) in
    let c = Array.length p in
    let r = ref false in
    for x = 0 to c - 3 do
      if boundary p.(x) then r := true
    done;
    !r
  in
  let has_end k =
    let _, p, e = runs.(k) in
    let c = Array.length p in
    let r = ref false in
    for x = 2 to c do
      let at = if x = c then e else p.(x) in
      if boundary at then r := true
    done;
    !r
  in
  (* last.(k): the furthest run a match continuing at run k can end in, or -1. *)
  let last = Array.make (m + 1) (-1) in
  for k = m - 1 downto 0 do
    last.(k) <-
      (if len k >= 2 && joined k && last.(k + 1) >= 0 then last.(k + 1)
       else if has_end k then k
       else -1)
  done;
  let found = ref false in
  for k = 0 to m - 1 do
    if has_start k && joined k && last.(k + 1) >= k + 4 then found := true
  done;
  !found

(* The pictographs lfm sets itself or documents use as typography: checkboxes, the rating star,
   ornaments. *)
let marks = "\u{2610}\u{2612}\u{2605}\u{2766}\u{2767}"

let issues s =
  let stand_in =
    Option.map
      (fun m ->
        {
          message = Printf.sprintf "%s reads as filler." (Text.quote m);
          hint =
            "Write sample content a real buyer would have: real-sounding names, places and numbers \
             they replace with their own.";
        })
      (Placeholder.find ~names:true s)
  in
  let shouting =
    if shouts s then
      Some
        {
          message = "A long run of capitals shouts.";
          hint = "Write it in sentence case; the theme sets headings apart.";
        }
    else None
  in
  let emoji =
    Option.map
      (fun (i, l) ->
        {
          message = Printf.sprintf "'%s' is an emoji." (String.sub s i l);
          hint = "Leave emoji out; a template reads as made by hand without them.";
        })
      (Utf8.emoji ~allow:marks s)
  in
  List.filter_map Fun.id [ stand_in; shouting; emoji ]

let%test "stand-ins are found by the words as written" =
  (match issues "Contact John Doe at Acme" with
    | [ i ] -> i.message = {|"John Doe" reads as filler.|}
    | _ -> false)
  && List.length (issues "Lorem ipsum dolor") = 1
  && issues "Maria Keller, Lindenweg 4, Bremen" = []

let%test "shouting is a long run of capitals, not acronyms" =
  (match issues "THIS OFFER ENDS VERY SOON TODAY" with
    | [ i ] -> Text.contains i.message "capitals"
    | _ -> false)
  && issues "The NASA and ESA budget" = []

let%test "degrees, numero, trademark signs and the marks lfm sets are typography, not emoji" =
  issues "Cool it to 5 \u{B0}C (41 \u{B0}F) within 2 hours. \u{2116} 4, \u{A9} Riverside\u{2122}"
  = []
  && issues "\u{2610} open \u{2612} done \u{2767} \u{2605}\u{2605}\u{2605}" = []
  && List.length (issues "Fire \u{26A0} drill \u{1F525}") = 1

let%test "one emoji issue however many emoji" =
  (match issues "Great job \u{1F389}" with
    | [ i ] -> i.message = "'\u{1F389}' is an emoji."
    | _ -> false)
  && List.length (issues "\u{1F389} \u{1F680} \u{2728}") = 1

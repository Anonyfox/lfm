open Lfm_base

type t = { start : int; break : int; stop : int }

let shy = 0xAD

(* Scripts whose lines may break between any two letters. *)
let breaks_anywhere cp =
  (cp >= 0x0E00 && cp <= 0x0EFF) (* Thai, Lao *)
  || (cp >= 0x1000 && cp <= 0x109F) (* Myanmar *)
  || (cp >= 0x1780 && cp <= 0x17FF) (* Khmer *)
  || (cp >= 0x2E80 && cp <= 0x9FFF) (* CJK, kana *)
  || (cp >= 0xAC00 && cp <= 0xD7AF) (* Hangul *)
  || (cp >= 0xF900 && cp <= 0xFAFF)
  || (cp >= 0xFF00 && cp <= 0xFFEF)
  || cp >= 0x20000

let letter cp = Utf8.word cp && not (breaks_anywhere cp)

(* Inside a word: letters, digits, soft hyphens, hyphens and apostrophes between them. *)
let inner cp =
  letter cp || cp = shy || cp = Char.code '-' || cp = 0x2010 || cp = Char.code '\'' || cp = 0x2019

let code_at text i = fst (Utf8.decode text i)

(* The token around byte [b]: from the white space before it to the white space after it. *)
let token text b =
  let n = String.length text in
  let rec back i =
    if i <= 0 then 0
    else
      let p = Utf8.prev text i in
      if Utf8.is_white (code_at text p) then i else back p
  in
  let rec fwd i =
    if i >= n then n
    else
      let cp, l = Utf8.decode text i in
      if Utf8.is_white cp then i else fwd (i + l)
  in
  (back b, fwd b)

(* The token without the punctuation around it: quotes, brackets, a full stop, a comma. *)
let core text (s, e) =
  let rec left i =
    if i >= e then i
    else
      let cp, l = Utf8.decode text i in
      if letter cp then i else left (i + l)
  in
  let rec right i =
    if i <= s then i
    else
      let p = Utf8.prev text i in
      if letter (code_at text p) then i else right p
  in
  let s' = left s in
  (s', max s' (right e))

let all_inner text s e =
  let rec go i =
    i >= e
    ||
    let cp, l = Utf8.decode text i in
    inner cp && go (i + l)
  in
  go s

let broken (t : Lfm_native.Style.text) =
  let text = t.text in
  let n = Array.length t.lines in
  List.filter_map
    (fun k ->
      let _, end_k = t.lines.(k) and b, _ = t.lines.(k + 1) in
      if end_k <> b || b <= 0 || b >= String.length text then None
      else
        (* A break at a soft hyphen shows its hyphen: hyphenated, not broken. *)
        let before i = if i <= 0 then None else Some (code_at text (Utf8.prev text i)) in
        match before b with
        | Some prev when letter prev && letter (code_at text b) ->
            let s, e = core text (token text b) in
            if s < b && b < e && all_inner text s e then Some { start = s; break = b; stop = e }
            else None
        | _ -> None)
    (List.init (max 0 (n - 1)) Fun.id)

let shown text w =
  let strip s = Text.replace_all s ~sub:"\xc2\xad" ~by:"" in
  strip (String.sub text w.start (w.break - w.start))
  ^ "|"
  ^ strip (String.sub text w.break (w.stop - w.break))

(* ── Tests ── *)

let%fixture text s lines : Lfm_native.Style.text =
  { root = 0; text = s; lines = Array.of_list lines; runs = [||]; inks = [||] }

let%fixture words s lines =
  let t = text s lines in
  List.map (shown s) (broken t)

let%test "a word broken between two letters, with its punctuation left out" =
  (* "Die Schädlingsbekämpfer, bitte" broken after "Schädlingsbekämp". *)
  let s = "Die Schädlingsbekämpfer, bitte" in
  let b = String.length "Die Schädlingsbekämp" in
  words s [ (0, b); (b, String.length s) ] = [ "Schädlingsbekämp|fer" ]

let%test "breaks at spaces, at hyphens, inside addresses and in CJK stay quiet" =
  let quiet s b = words s [ (0, b); (b, String.length s) ] = [] in
  quiet "zwei Wörter" (String.length "zwei ")
  && quiet "E-Mail-Adresse" (String.length "E-Mail-")
  && quiet "see example.com/kontakt" (String.length "see example.com/kon")
  && quiet "請在這裡寫" (String.length "請在")
  && quiet "+7 °C" (String.length "+7 ")

let%test "a break after a form control or an image is no broken word" =
  (* An atomic inline lays out as U+FFFC; a line may break after it, as before "50%" here. *)
  let s = "\xef\xbf\xbc50% agent default" in
  words s [ (0, 3); (3, String.length s) ] = []

let%test "a break at a soft hyphen shows its hyphen, so it stays quiet" =
  let s = "Schädlings\xc2\xadbekämpfer" in
  let b = String.length "Schädlings\xc2\xad" in
  words s [ (0, b); (b, String.length s) ] = []

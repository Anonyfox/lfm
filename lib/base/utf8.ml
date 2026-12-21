(* UTF-8 text by code point: what template filters need so that "é" counts as one letter and a slice
   never cuts one in half. Invalid bytes pass through as single units. *)

(* Whether a byte begins a code point (is not a continuation byte): columns count these. *)
let begins c = Char.code c land 0xC0 <> 0x80

(* The code point at byte [i] and its length in bytes; an invalid byte is U+FFFD of length 1. *)
let decode s i =
  let c = Char.code (String.get s i) in
  if c < 0x80 then (c, 1)
  else
    let d = String.get_utf_8_uchar s i in
    (Uchar.to_int (Uchar.utf_decode_uchar d), Uchar.utf_decode_length d)

(* The code point at byte [i], and its length in bytes: {!decode}'s halves, for loops that read a
   byte at a time and would otherwise make a pair for each. ASCII is read as it is. *)
let code s i =
  let c = Char.code (String.get s i) in
  if c < 0x80 then c else Uchar.to_int (Uchar.utf_decode_uchar (String.get_utf_8_uchar s i))

let size s i =
  if Char.code (String.get s i) < 0x80 then 1
  else Uchar.utf_decode_length (String.get_utf_8_uchar s i)

(* The start of the code point before byte [i]; 0 at the start of the text. *)
let prev s i =
  let j = ref (i - 1) in
  while !j > 0 && not (begins s.[!j]) do
    decr j
  done;
  max 0 !j

let code_points s =
  let n = String.length s in
  let rec go i acc =
    if i >= n then Array.of_list (List.rev acc)
    else
      let c, l = decode s i in
      go (i + l) (c :: acc)
  in
  go 0 []

(* The byte offset where each code point starts, and the end. *)
let starts s =
  let n = String.length s in
  let rec go i acc =
    if i >= n then List.rev (n :: acc)
    else
      let d = String.get_utf_8_uchar s i in
      go (i + Uchar.utf_decode_length d) (i :: acc)
  in
  Array.of_list (go 0 [])

let length s =
  let n = String.length s in
  let rec go i k =
    if i >= n then k
    else if Char.code (String.unsafe_get s i) < 0x80 then go (i + 1) (k + 1)
    else go (i + Uchar.utf_decode_length (String.get_utf_8_uchar s i)) (k + 1)
  in
  go 0 0

(* Code points [lo, hi), clamped. Walks only as far as [hi]: s[:3] of a long text reads three. *)
let sub s lo hi =
  let n = String.length s in
  let lo = max 0 lo in
  if hi <= lo then ""
  else
    (* The byte offset of code point [k], or the end of the text before it. *)
    let rec skip i k =
      if k = 0 || i >= n then i
      else skip (i + Uchar.utf_decode_length (String.get_utf_8_uchar s i)) (k - 1)
    in
    let a = skip 0 lo in
    let b = skip a (hi - lo) in
    String.sub s a (b - a)

let clip n s = if length s > n then sub s 0 (n - 1) ^ "\xe2\x80\xa6" else s

let reverse s =
  let st = starts s in
  let b = Buffer.create (String.length s) in
  for k = Array.length st - 2 downto 0 do
    Buffer.add_substring b s st.(k) (st.(k + 1) - st.(k))
  done;
  Buffer.contents b

(* Simple case mapping for Latin (Basic, Latin-1, Extended-A), Greek (accented letters included) and
   Cyrillic. *)
let lower_cp c =
  if c >= 0x41 && c <= 0x5A then c + 0x20
  else if c >= 0xC0 && c <= 0xDE && c <> 0xD7 then c + 0x20
  else if c = 0x178 then 0xFF
  else if c >= 0x100 && c <= 0x137 && c land 1 = 0 && c <> 0x130 then c + 1
  else if c = 0x130 then 0x69
  else if c >= 0x139 && c <= 0x148 && c land 1 = 1 then c + 1
  else if c >= 0x14A && c <= 0x177 && c land 1 = 0 then c + 1
  else if c >= 0x179 && c <= 0x17E && c land 1 = 1 then c + 1
  else if c >= 0x391 && c <= 0x3AB && c <> 0x3A2 then c + 0x20
  else if c = 0x386 then 0x3AC
  else if c >= 0x388 && c <= 0x38A then c + 0x25
  else if c = 0x38C then 0x3CC
  else if c = 0x38E || c = 0x38F then c + 0x3F
  else if c >= 0x410 && c <= 0x42F then c + 0x20
  else if c >= 0x400 && c <= 0x40F then c + 0x50
  else c

let upper_cp c =
  if c >= 0x61 && c <= 0x7A then c - 0x20
  else if c >= 0xE0 && c <= 0xFE && c <> 0xF7 then c - 0x20
  else if c = 0xFF then 0x178
  else if c >= 0x101 && c <= 0x137 && c land 1 = 1 && c <> 0x131 then c - 1
  else if c = 0x131 then 0x49
  else if c >= 0x13A && c <= 0x148 && c land 1 = 0 then c - 1
  else if c >= 0x14B && c <= 0x177 && c land 1 = 1 then c - 1
  else if c >= 0x17A && c <= 0x17E && c land 1 = 0 then c - 1
  else if c >= 0x3B1 && c <= 0x3CB && c <> 0x3C2 then c - 0x20
  else if c = 0x3AC then 0x386
  else if c >= 0x3AD && c <= 0x3AF then c - 0x25
  else if c = 0x3CC then 0x38C
  else if c = 0x3CD || c = 0x3CE then c - 0x3F
  else if c = 0x3C2 then 0x3A3
  else if c >= 0x430 && c <= 0x44F then c - 0x20
  else if c >= 0x450 && c <= 0x45F then c - 0x50
  else c

(* Python's whitespace, which Jinja's trim strips: ASCII space, tab, line breaks, \x0b, \x0c,
   \x1c-\x1f, and Unicode's spaces and line separators. *)
let is_white = function
  | 0x09 | 0x0A | 0x0B | 0x0C | 0x0D | 0x1C | 0x1D | 0x1E | 0x1F | 0x20 | 0x85 | 0xA0 | 0x1680
  | 0x2028 | 0x2029 | 0x202F | 0x205F | 0x3000 ->
      true
  | c -> c >= 0x2000 && c <= 0x200A

let trim s =
  let n = String.length s in
  let rec start i =
    if i >= n then n
    else
      let c, l = decode s i in
      if is_white c then start (i + l) else i
  in
  let a = start 0 in
  (* From the end: the last code point that is not white. *)
  let rec scan i last =
    if i >= n then last
    else
      let c, l = decode s i in
      scan (i + l) (if is_white c then last else i + l)
  in
  let b = scan a a in
  String.sub s a (b - a)

let map_case f s =
  let n = String.length s in
  (* ASCII-only text, the common case, needs no decoding. *)
  if String.for_all (fun c -> Char.code c < 0x80) s then
    String.map (fun c -> Char.chr (f (Char.code c))) s
  else
    let b = Buffer.create n in
    let rec go i =
      if i < n then (
        let d = String.get_utf_8_uchar s i in
        let len = Uchar.utf_decode_length d in
        if Uchar.utf_decode_is_valid d then
          Buffer.add_utf_8_uchar b (Uchar.of_int (f (Uchar.to_int (Uchar.utf_decode_uchar d))))
        else Buffer.add_substring b s i len;
        go (i + len))
    in
    go 0;
    Buffer.contents b

(* 0: lowercase ASCII, 1: ASCII with a capital, 2: other bytes too. *)
let rec ascii_case s i capital =
  if i >= String.length s then if capital then 1 else 0
  else
    let c = String.unsafe_get s i in
    if c >= '\x80' then 2 else ascii_case s (i + 1) (capital || (c >= 'A' && c <= 'Z'))

(* Most words are lowercase ASCII already: those come back as they are, without a copy. *)
let lowercase s =
  match ascii_case s 0 false with
  | 0 -> s
  | 1 -> String.map Char.lowercase_ascii s
  | _ -> map_case lower_cp s

(* As Python's str.upper, which Jinja's upper is: ß has no capital of one letter and becomes SS. *)
let uppercase s =
  let u = map_case upper_cp s in
  if Text.contains u "\xc3\x9f" then Text.replace_all u ~sub:"\xc3\x9f" ~by:"SS" else u

let%test "code and size are decode's halves, at every byte of valid and broken text" =
  let s = "aé€😀\xff\xc3(\xe2\x82 z" in
  List.for_all (fun i -> (code s i, size s i) = decode s i) (List.init (String.length s) Fun.id)
  && (match decode s (String.length s) with _ -> false | exception Invalid_argument _ -> true)
  && match code s (-1) with _ -> false | exception Invalid_argument _ -> true

let%prop "lowercase is lower_cp on every code point, ASCII or not" =
  Fennec_hunt_prop.forall ~count:500
    QCheck2.Gen.(
      string_size
        ~gen:(oneof_list [ 'a'; 'Z'; 'q'; ' '; '\xc3'; '\x84'; '\xa4'; '\xff' ])
        (int_range 0 12))
    (fun s -> lowercase s = map_case lower_cp s)

let%test "code points, not bytes" =
  length "éa" = 2
  && reverse "éa" = "aé"
  && sub "Straße" 0 5 = "Straß"
  && sub "日本語" 1 10 = "本語"
  && lowercase "ÄÖÜ ÉÈ Ğİ ΑΩ ДЁ" = "äöü éè ği αω дё"
  && uppercase "straße ăę ωσς жё" = "STRASSE ĂĘ ΩΣΣ ЖЁ"
  && lowercase "ABC" = "abc"
  && reverse "a\xffb" = "b\xffa"

let%test "clip keeps a short text, cuts a long one to n code points with an ellipsis" =
  clip 3 "abc" = "abc"
  && clip 3 "abcd" = "ab\xe2\x80\xa6"
  && clip 2 "\xc3\xa4\xc3\xb6\xc3\xbc" = "\xc3\xa4\xe2\x80\xa6"

let%test "slices walk only as far as they need, and clamp" =
  sub "h\xc3\xa9llo" 0 2 = "h\xc3\xa9"
  && sub "h\xc3\xa9llo" 1 100 = "\xc3\xa9llo"
  && sub "abc" (-3) 1 = "a"
  && sub "abc" 2 1 = ""
  && sub "" 0 5 = ""

let%test "Greek with accents maps both ways" =
  uppercase "\xce\xac\xce\xbb\xcf\x86\xce\xb1" = "\xce\x86\xce\x9b\xce\xa6\xce\x91"
  && lowercase "\xce\x8f\xce\x8c" = "\xcf\x8e\xcf\x8c"

(* A letter or digit at a code point: ASCII ones, and every code point from Latin-1's letters on
   that is not punctuation, a symbol, an arrow, a pictograph or a special (U+FFF0 on: the
   placeholder a laid-out text holds for an image or a form control, the replacement character). *)
let word c =
  (c >= 0x30 && c <= 0x39)
  || (c >= 0x41 && c <= 0x5a)
  || (c >= 0x61 && c <= 0x7a)
  || c >= 0xc0 && c <> 0xd7 && c <> 0xf7
     && not
          ((c >= 0x2000 && c <= 0x2bff)
          || (c >= 0x3000 && c <= 0x303f)
          || (c >= 0xfe00 && c <= 0xfe0f)
          || (c >= 0x1f000 && c <= 0x1faff)
          || (c >= 0xe000 && c <= 0xf8ff)
          || (c >= 0xfff0 && c <= 0xffff))

let quote_mark c =
  c = 0x22 || c = 0xab || c = 0xbb || c = 0x201c || c = 0x201d || c = 0x201e || c = 0x2039
  || c = 0x203a

let single_quote c = c = 0x27 || c = 0x2018 || c = 0x2019 || c = 0x201a || c = 0x2039 || c = 0x203a

let word_at s i =
  i >= 0
  && i < String.length s
  &&
  match s.[i] with
  | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> true
  | c when Char.code c < 0x80 -> false
  | _ -> word (fst (decode s i))

let find_word ?(from = 0) s w =
  let m = String.length w in
  let rec go k =
    match if m = 0 then None else Text.find ~from:k s w with
    | None -> None
    | Some j ->
        if (j = 0 || not (word_at s (prev s j))) && not (word_at s (j + m)) then Some j
        else go (j + 1)
  in
  go from

let has_word s w = find_word s w <> None

let%test "whole words, by code point: no match inside café or before an accent" =
  has_word "the caf\u{E9} opens" "caf\u{E9}"
  && (not (has_word "the caf\u{E9} opens" "caf"))
  && (not (has_word "\u{FC}ber" "ber"))
  && has_word "faq, help" "faq"
  && (not (has_word "faqs" "faq"))
  && has_word "(\u{201E}faq\u{201C})" "faq"
  && find_word ~from:1 "faq faq" "faq" = Some 4
  && not (has_word "abc" "")

(* Extended_Pictographic from U+2300 on (Unicode 15.1 emoji-data), and the regional indicators. *)
let pictographs =
  [| (0x231A, 0x231B); (0x2328, 0x2328); (0x2388, 0x2388); (0x23CF, 0x23CF); (0x23E9, 0x23F3);
     (0x23F8, 0x23FA); (0x24C2, 0x24C2); (0x25AA, 0x25AB); (0x25B6, 0x25B6); (0x25C0, 0x25C0);
     (0x25FB, 0x25FE); (0x2600, 0x2605); (0x2607, 0x2612); (0x2614, 0x2685); (0x2690, 0x2705);
     (0x2708, 0x2712); (0x2714, 0x2714); (0x2716, 0x2716); (0x271D, 0x271D); (0x2721, 0x2721);
     (0x2728, 0x2728); (0x2733, 0x2734); (0x2744, 0x2744); (0x2747, 0x2747); (0x274C, 0x274C);
     (0x274E, 0x274E); (0x2753, 0x2755); (0x2757, 0x2757); (0x2763, 0x2767); (0x2795, 0x2797);
     (0x27A1, 0x27A1); (0x27B0, 0x27B0); (0x27BF, 0x27BF); (0x2934, 0x2935); (0x2B05, 0x2B07);
     (0x2B1B, 0x2B1C); (0x2B50, 0x2B50); (0x2B55, 0x2B55); (0x3030, 0x3030); (0x303D, 0x303D);
     (0x3297, 0x3297); (0x3299, 0x3299); (0x1F000, 0x1F0FF); (0x1F10D, 0x1F10F);
     (0x1F12F, 0x1F12F); (0x1F16C, 0x1F171); (0x1F17E, 0x1F17F); (0x1F18E, 0x1F18E);
     (0x1F191, 0x1F19A); (0x1F1AD, 0x1F1FF); (0x1F201, 0x1F20F); (0x1F21A, 0x1F21A);
     (0x1F22F, 0x1F22F); (0x1F232, 0x1F23A); (0x1F23C, 0x1F23F); (0x1F249, 0x1F3FA);
     (0x1F400, 0x1F53D); (0x1F546, 0x1F64F); (0x1F680, 0x1F6FF); (0x1F774, 0x1F77F);
     (0x1F7D5, 0x1F7FF); (0x1F80C, 0x1F80F); (0x1F848, 0x1F84F); (0x1F85A, 0x1F85F);
     (0x1F888, 0x1F88F); (0x1F8AE, 0x1F8FF); (0x1F90C, 0x1F93A); (0x1F93C, 0x1F945);
     (0x1F947, 0x1FAFF); (0x1FC00, 0x1FFFD) |]
[@@ocamlformat "disable"]

let pictograph c =
  c >= 0x231A
  &&
  let rec go a b =
    a < b
    &&
    let m = (a + b) / 2 in
    let lo, hi = pictographs.(m) in
    if c < lo then go a m else if c > hi then go (m + 1) b else true
  in
  go 0 (Array.length pictographs)

let emoji ?(allow = "") ?(from = 0) s =
  let n = String.length s in
  let allowed c = c < 0x80 || (allow <> "" && Array.mem c (code_points allow)) in
  let rec go i =
    if i >= n then None
    else
      let c, l = decode s i in
      let selector = i + l + 3 <= n && String.sub s (i + l) 3 = "\xef\xb8\x8f" in
      if pictograph c && not (allowed c) then Some (i, if selector then l + 3 else l)
      else if selector && c >= 0x100 && not (allowed c) then Some (i, l + 3)
      else go (i + l)
  in
  go from

let%test
    "emoji: pictographs, flags and symbols shown as emoji; typography and allowed marks are not" =
  let first ?allow s = Option.map (fun (i, l) -> String.sub s i l) (emoji ?allow s) in
  first "Launch \u{1F680} now" = Some "\u{1F680}"
  && first "Made with \u{2665} here" = Some "\u{2665}"
  && first "\u{1F1E9}\u{1F1EA}" = Some "\u{1F1E9}"
  && first "go \u{2194}\u{FE0F}" = Some "\u{2194}\u{FE0F}"
  && first "5 \u{B0}C, \u{A9} 2026, Acme\u{2122}, \u{2116} 4, \u{2192} next, \u{25A0} \u{2022}"
     = None
  && first ~allow:"\u{2610}\u{2612}\u{2605}" "\u{2610} yes \u{2612} no \u{2605}" = None
  && first ~allow:"\u{2605}" "\u{2605} \u{2728}" = Some "\u{2728}"
  && emoji ~from:5 "\u{1F680} a \u{1F680}" = Some (7, 4)

let%test "decode, prev and code points step by code point; invalid bytes are units" =
  decode "a\xc3\xa9" 1 = (0xe9, 2)
  && decode "\xff" 0 = (0xfffd, 1)
  && prev "a\xc3\xa9b" 3 = 1
  && prev "a\xc3\xa9b" 1 = 0
  && prev "" 0 = 0
  && code_points "h\xc3\xa9\xe2\x80\xa6" = [| 0x68; 0xe9; 0x2026 |]
  && is_white 0x3000 && is_white 0xa0
  && not (is_white 0x41)

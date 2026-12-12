(* UTF-8 text by code point: what template filters need so that "é" counts as one letter and a slice
   never cuts one in half. Invalid bytes pass through as single units. *)

(* Whether a byte begins a code point (is not a continuation byte): columns count these. *)
let begins c = Char.code c land 0xC0 <> 0x80

(* The code point at byte [i] and its length in bytes; an invalid byte is U+FFFD of length 1. *)
let decode s i =
  let d = String.get_utf_8_uchar s i in
  (Uchar.to_int (Uchar.utf_decode_uchar d), Uchar.utf_decode_length d)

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
    if i >= n then k else go (i + Uchar.utf_decode_length (String.get_utf_8_uchar s i)) (k + 1)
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

let lowercase = map_case lower_cp

(* As Python's str.upper, which Jinja's upper is: ß has no capital of one letter and becomes SS. *)
let uppercase s =
  let u = map_case upper_cp s in
  if Text.contains u "\xc3\x9f" then Text.replace_all u ~sub:"\xc3\x9f" ~by:"SS" else u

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
   that is not punctuation, a symbol, an arrow or a pictograph. *)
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
          || (c >= 0xe000 && c <= 0xf8ff))

let quote_mark c =
  c = 0x22 || c = 0xab || c = 0xbb || c = 0x201c || c = 0x201d || c = 0x201e || c = 0x2039
  || c = 0x203a

let%test "decode, prev and code points step by code point; invalid bytes are units" =
  decode "a\xc3\xa9" 1 = (0xe9, 2)
  && decode "\xff" 0 = (0xfffd, 1)
  && prev "a\xc3\xa9b" 3 = 1
  && prev "a\xc3\xa9b" 1 = 0
  && prev "" 0 = 0
  && code_points "h\xc3\xa9\xe2\x80\xa6" = [| 0x68; 0xe9; 0x2026 |]
  && is_white 0x3000 && is_white 0xa0
  && not (is_white 0x41)

(* lfm's own Markdown: a block parser with a line on every node, read in the office profile that
   documents (and later decks) are written in. The dialect is Go lfm's (goldmark with tables, task
   lists and the typographer, plus lfm's ::: directives, ==fields== and ties), reproduced here by
   hand: no regular expressions, every scan linear. *)

open Lfm_base

(* ── The model ── *)

type inline = {
  text : string;
  bold : bool;
  italic : bool;
  fill : bool;
  link : string option;
  break : bool;
}

let run text = { text; bold = false; italic = false; fill = false; link = None; break = false }
let line_break = { (run "") with break = true }

type item = { level : int; check : bool; checked : bool; inlines : inline list }
type align = Left | Center | Right
type table = { align : align option list; head : inline list list; rows : inline list list list }
type size = Fit | Mm of float | Share of float
type figure = { src : string; alt : string; size : size }
type field = { label : inline list; value : inline list }

type kind =
  | Para of inline list
  | Heading of int * inline list
  | Title of inline list
  | Subtitle of inline list
  | List of { ordered : bool; items : item list }
  | Table of table
  | Image of figure
  | Page_break
  | Ornament
  | Box of block list
  | Columns of { cols : block list list; widths : float list }
  | Form of field list
  | Signature of field list

and block = { kind : kind; line : int; center : bool }

type problem = { line : int; message : string; hint : string }
type setting = { key : string; value : string; line : int }

(* ── Characters, classed as Go and goldmark class them ── *)

let ascii_punct = function '!' .. '/' | ':' .. '@' | '[' .. '`' | '{' .. '~' -> true | _ -> false

(* goldmark's util.IsSpace on a byte. *)
let ascii_space = function ' ' | '\t' | '\n' | '\x0b' | '\x0c' | '\r' -> true | _ -> false

(* RE2's \s, which Go's patterns used: no vertical tab. *)
let re_space = function ' ' | '\t' | '\n' | '\x0c' | '\r' -> true | _ -> false
let ascii_digit c = c >= '0' && c <= '9'
let ascii_alpha c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
let ascii_alnum c = ascii_alpha c || ascii_digit c

(* unicode.IsSpace. *)
let space_cp = function
  | 0x09 | 0x0a | 0x0b | 0x0c | 0x0d | 0x20 | 0x85 | 0xa0 | 0x1680 | 0x2028 | 0x2029 | 0x202f
  | 0x205f | 0x3000 ->
      true
  | c -> c >= 0x2000 && c <= 0x200a

(* Sorted, merged code point ranges, searched by halves. *)
let ranges pairs =
  let sorted = List.sort compare pairs in
  let merged =
    List.fold_left
      (fun acc (lo, hi) ->
        match acc with
        | (plo, phi) :: rest when lo <= phi + 1 -> (plo, max hi phi) :: rest
        | _ -> (lo, hi) :: acc)
      [] sorted
    |> List.rev
  in
  (Array.of_list (List.map fst merged), Array.of_list (List.map snd merged))

let in_ranges (los, his) cp =
  let rec go a b =
    if a >= b then false
    else
      let m = (a + b) / 2 in
      if cp < los.(m) then go a m else if cp > his.(m) then go (m + 1) b else true
  in
  go 0 (Array.length los)

(* Unicode's So, other symbols: what the sample check reads as an emoji or a pictograph. *)
let so_pairs =
  [
    (0xa6, 0xa6); (0xa9, 0xa9); (0xae, 0xae); (0xb0, 0xb0); (0x482, 0x482); (0x58d, 0x58e);
    (0x60e, 0x60f); (0x6de, 0x6de); (0x6e9, 0x6e9); (0x6fd, 0x6fe); (0x7f6, 0x7f6); (0x9fa, 0x9fa);
    (0xb70, 0xb70); (0xbf3, 0xbf8); (0xbfa, 0xbfa); (0xc7f, 0xc7f); (0xd4f, 0xd4f); (0xd79, 0xd79);
    (0xf01, 0xf03); (0xf13, 0xf13); (0xf15, 0xf17); (0xf1a, 0xf1f); (0xf34, 0xf34); (0xf36, 0xf36);
    (0xf38, 0xf38); (0xfbe, 0xfc5); (0xfc7, 0xfcc); (0xfce, 0xfcf); (0xfd5, 0xfd8);
    (0x109e, 0x109f); (0x1390, 0x1399); (0x166d, 0x166d); (0x1940, 0x1940); (0x19de, 0x19ff);
    (0x1b61, 0x1b6a); (0x1b74, 0x1b7c); (0x2100, 0x2101); (0x2103, 0x2106); (0x2108, 0x2109);
    (0x2114, 0x2114); (0x2116, 0x2117); (0x211e, 0x2123); (0x2125, 0x2125); (0x2127, 0x2127);
    (0x2129, 0x2129); (0x212e, 0x212e); (0x213a, 0x213b); (0x214a, 0x214a); (0x214c, 0x214d);
    (0x214f, 0x214f); (0x218a, 0x218b); (0x2195, 0x2199); (0x219c, 0x219f); (0x21a1, 0x21a2);
    (0x21a4, 0x21a5); (0x21a7, 0x21ad); (0x21af, 0x21cd); (0x21d0, 0x21d1); (0x21d3, 0x21d3);
    (0x21d5, 0x21f3); (0x2300, 0x2307); (0x230c, 0x231f); (0x2322, 0x2328); (0x232b, 0x237b);
    (0x237d, 0x239a); (0x23b4, 0x23db); (0x23e2, 0x2426); (0x2440, 0x244a); (0x249c, 0x24e9);
    (0x2500, 0x25b6); (0x25b8, 0x25c0); (0x25c2, 0x25f7); (0x2600, 0x266e); (0x2670, 0x2767);
    (0x2794, 0x27bf); (0x2800, 0x28ff); (0x2b00, 0x2b2f); (0x2b45, 0x2b46); (0x2b4d, 0x2b73);
    (0x2b76, 0x2b95); (0x2b97, 0x2bff); (0x2ce5, 0x2cea); (0x2e50, 0x2e51); (0x2e80, 0x2e99);
    (0x2e9b, 0x2ef3); (0x2f00, 0x2fd5); (0x2ff0, 0x2fff); (0x3004, 0x3004); (0x3012, 0x3013);
    (0x3020, 0x3020); (0x3036, 0x3037); (0x303e, 0x303f); (0x3190, 0x3191); (0x3196, 0x319f);
    (0x31c0, 0x31e3); (0x31ef, 0x31ef); (0x3200, 0x321e); (0x322a, 0x3247); (0x3250, 0x3250);
    (0x3260, 0x327f); (0x328a, 0x32b0); (0x32c0, 0x33ff); (0x4dc0, 0x4dff); (0xa490, 0xa4c6);
    (0xa828, 0xa82b); (0xa836, 0xa837); (0xa839, 0xa839); (0xaa77, 0xaa79); (0xfd40, 0xfd4f);
    (0xfdcf, 0xfdcf); (0xfdfd, 0xfdff); (0xffe4, 0xffe4); (0xffe8, 0xffe8); (0xffed, 0xffee);
    (0xfffc, 0xfffd); (0x1d000, 0x1d0f5); (0x1d100, 0x1d126); (0x1d129, 0x1d164);
    (0x1d16a, 0x1d16c); (0x1d183, 0x1d184); (0x1d18c, 0x1d1a9); (0x1d1ae, 0x1d1ea);
    (0x1d200, 0x1d241); (0x1d245, 0x1d245); (0x1d300, 0x1d356); (0x1f000, 0x1f02b);
    (0x1f030, 0x1f093); (0x1f0a0, 0x1f0f5); (0x1f10d, 0x1f1ad); (0x1f1e6, 0x1f202);
    (0x1f210, 0x1f23b); (0x1f240, 0x1f248); (0x1f250, 0x1f251); (0x1f260, 0x1f265);
    (0x1f300, 0x1f3fa); (0x1f400, 0x1f6d7); (0x1f6dc, 0x1f6ec); (0x1f6f0, 0x1f6fc);
    (0x1f700, 0x1f776); (0x1f77b, 0x1f7d9); (0x1f7e0, 0x1f7eb); (0x1f7f0, 0x1f7f0);
    (0x1f800, 0x1f80b); (0x1f810, 0x1f847); (0x1f850, 0x1f859); (0x1f860, 0x1f887);
    (0x1f890, 0x1f8ad); (0x1f8b0, 0x1f8b1); (0x1f900, 0x1fa53); (0x1fa60, 0x1fa6d);
    (0x1fa70, 0x1fa7c); (0x1fa80, 0x1fa88); (0x1fa90, 0x1fabd); (0x1fabf, 0x1fac5);
    (0x1face, 0x1fadb); (0x1fae0, 0x1fae8); (0x1faf0, 0x1faf8); (0x1fb00, 0x1fb92);
    (0x1fb94, 0x1fbca);
  ]
[@@ocamlformat "disable"]

let so_table = ranges so_pairs

(* The other symbols (Sm, Sc, Sk) above ASCII. *)
let symbol_table =
  ranges
    (so_pairs
    @ [
        (0xa2, 0xa5); (0xa8, 0xa8); (0xac, 0xac); (0xaf, 0xaf); (0xb1, 0xb1); (0xb4, 0xb4);
        (0xb8, 0xb8); (0xd7, 0xd7); (0xf7, 0xf7); (0x2c2, 0x2c5); (0x2d2, 0x2df); (0x2e5, 0x2eb);
        (0x2ed, 0x2ed); (0x2ef, 0x2ff); (0x375, 0x375); (0x384, 0x385); (0x3f6, 0x3f6);
        (0x58f, 0x58f); (0x606, 0x608); (0x60b, 0x60b); (0x9f2, 0x9f3); (0x9fb, 0x9fb);
        (0xaf1, 0xaf1); (0xbf9, 0xbf9); (0xe3f, 0xe3f); (0x17db, 0x17db); (0x1fbd, 0x1fbd);
        (0x1fbf, 0x1fc1); (0x1fcd, 0x1fcf); (0x1fdd, 0x1fdf); (0x1fed, 0x1fef); (0x1ffd, 0x1ffe);
        (0x2044, 0x2044); (0x2052, 0x2052); (0x207a, 0x207c); (0x208a, 0x208c); (0x20a0, 0x20c0);
        (0x2118, 0x2118); (0x2140, 0x2144); (0x214b, 0x214b); (0x2190, 0x2194); (0x219a, 0x219b);
        (0x21a0, 0x21a0); (0x21a3, 0x21a3); (0x21a6, 0x21a6); (0x21ae, 0x21ae); (0x21ce, 0x21cf);
        (0x21d2, 0x21d2); (0x21d4, 0x21d4); (0x21f4, 0x22ff); (0x2320, 0x2321); (0x237c, 0x237c);
        (0x239b, 0x23b3); (0x23dc, 0x23e1); (0x25b7, 0x25b7); (0x25c1, 0x25c1); (0x25f8, 0x25ff);
        (0x266f, 0x266f); (0x27c0, 0x27c4); (0x27c7, 0x27e5); (0x27f0, 0x27ff); (0x2900, 0x2982);
        (0x2999, 0x29d7); (0x29dc, 0x29fb); (0x29fe, 0x2aff); (0x2b30, 0x2b44); (0x2b47, 0x2b4c);
        (0x309b, 0x309c); (0xa700, 0xa716); (0xa720, 0xa721); (0xa789, 0xa78a); (0xfb29, 0xfb29);
        (0xfbb2, 0xfbc2); (0xfdfc, 0xfdfc); (0xfe62, 0xfe62); (0xfe64, 0xfe66); (0xfe69, 0xfe69);
        (0xff04, 0xff04); (0xff0b, 0xff0b); (0xff1c, 0xff1e); (0xff3e, 0xff3e); (0xff40, 0xff40);
        (0xff5c, 0xff5c); (0xff5e, 0xff5e); (0xffe0, 0xffe3); (0xffe5, 0xffe6); (0xffe9, 0xffec);
        (0x1eef0, 0x1eef1); (0x1f3fb, 0x1f3ff);
      ])
[@@ocamlformat "disable"]

(* Unicode's punctuation (P) above ASCII. *)
let punct_table =
  ranges
    [
      (0xa1, 0xa1); (0xa7, 0xa7); (0xab, 0xab); (0xb6, 0xb7); (0xbb, 0xbb); (0xbf, 0xbf);
      (0x37e, 0x37e); (0x387, 0x387); (0x55a, 0x55f); (0x589, 0x58a); (0x5be, 0x5be);
      (0x5c0, 0x5c0); (0x5c3, 0x5c3); (0x5c6, 0x5c6); (0x5f3, 0x5f4); (0x609, 0x60a);
      (0x60c, 0x60d); (0x61b, 0x61b); (0x61d, 0x61f); (0x66a, 0x66d); (0x6d4, 0x6d4);
      (0x700, 0x70d); (0x964, 0x965); (0x970, 0x970); (0xe4f, 0xe4f); (0xe5a, 0xe5b);
      (0xf04, 0xf12); (0xf14, 0xf14); (0xf3a, 0xf3d); (0xf85, 0xf85); (0x10fb, 0x10fb);
      (0x1360, 0x1368); (0x166e, 0x166e); (0x169b, 0x169c); (0x16eb, 0x16ed); (0x17d4, 0x17d6);
      (0x17d8, 0x17da); (0x1800, 0x180a); (0x2010, 0x2027); (0x2030, 0x2043); (0x2045, 0x2051);
      (0x2053, 0x205e); (0x207d, 0x207e); (0x208d, 0x208e); (0x2308, 0x230b); (0x2329, 0x232a);
      (0x2768, 0x2775); (0x27c5, 0x27c6); (0x27e6, 0x27ef); (0x2983, 0x2998); (0x29d8, 0x29db);
      (0x29fc, 0x29fd); (0x2cf9, 0x2cfc); (0x2cfe, 0x2cff); (0x2d70, 0x2d70); (0x2e00, 0x2e2e);
      (0x2e30, 0x2e4f); (0x2e52, 0x2e5d); (0x3001, 0x3003); (0x3008, 0x3011); (0x3014, 0x301f);
      (0x3030, 0x3030); (0x303d, 0x303d); (0x30a0, 0x30a0); (0x30fb, 0x30fb); (0xa4fe, 0xa4ff);
      (0xa60d, 0xa60f); (0xa673, 0xa673); (0xa67e, 0xa67e); (0xa6f2, 0xa6f7); (0xa874, 0xa877);
      (0xa8ce, 0xa8cf); (0xa8f8, 0xa8fa); (0xa8fc, 0xa8fc); (0xa92e, 0xa92f); (0xa95f, 0xa95f);
      (0xa9c1, 0xa9cd); (0xa9de, 0xa9df); (0xaa5c, 0xaa5f); (0xaade, 0xaadf); (0xaaf0, 0xaaf1);
      (0xabeb, 0xabeb); (0xfd3e, 0xfd3f); (0xfe10, 0xfe19); (0xfe30, 0xfe52); (0xfe54, 0xfe61);
      (0xfe63, 0xfe63); (0xfe68, 0xfe68); (0xfe6a, 0xfe6b); (0xff01, 0xff03); (0xff05, 0xff0a);
      (0xff0c, 0xff0f); (0xff1a, 0xff1b); (0xff1f, 0xff20); (0xff3b, 0xff3d); (0xff3f, 0xff3f);
      (0xff5b, 0xff5b); (0xff5d, 0xff5d); (0xff5f, 0xff65);
    ]
[@@ocamlformat "disable"]

(* Decimal digits (Nd) above ASCII. *)
let digit_table =
  ranges
    [
      (0x660, 0x669); (0x6f0, 0x6f9); (0x7c0, 0x7c9); (0x966, 0x96f); (0x9e6, 0x9ef);
      (0xa66, 0xa6f); (0xae6, 0xaef); (0xb66, 0xb6f); (0xbe6, 0xbef); (0xc66, 0xc6f);
      (0xce6, 0xcef); (0xd66, 0xd6f); (0xde6, 0xdef); (0xe50, 0xe59); (0xed0, 0xed9);
      (0xf20, 0xf29); (0x1040, 0x1049); (0x1090, 0x1099); (0x17e0, 0x17e9); (0x1810, 0x1819);
      (0xff10, 0xff19);
    ]
[@@ocamlformat "disable"]

let is_so cp = cp >= 0x80 && in_ranges so_table cp

let is_symbol cp =
  if cp < 0x80 then
    match Char.chr cp with
    | '$' | '+' | '<' | '=' | '>' | '^' | '`' | '|' | '~' -> true
    | _ -> false
  else in_ranges symbol_table cp

let is_punct cp =
  if cp < 0x80 then ascii_punct (Char.chr cp) && not (is_symbol cp) else in_ranges punct_table cp

let punct_or_symbol cp = is_punct cp || is_symbol cp
let is_digit cp = (cp >= 0x30 && cp <= 0x39) || (cp >= 0x80 && in_ranges digit_table cp)

let is_letter cp =
  if cp < 0x80 then ascii_alpha (Char.chr cp)
  else
    cp = 0xaa || cp = 0xb5 || cp = 0xba
    || cp >= 0xc0 && cp <> 0xd7 && cp <> 0xf7
       && (not (cp >= 0x300 && cp <= 0x36f))
       && (not (cp >= 0x2000 && cp <= 0x206f))
       && (not (cp >= 0xe000 && cp <= 0xf8ff))
       && (not (cp >= 0xfe00 && cp <= 0xfe0f))
       && cp < 0xfff0
       && (not (space_cp cp))
       && (not (punct_or_symbol cp))
       && not (is_digit cp)

let is_upper cp = (cp >= 0x41 && cp <= 0x5a) || (cp >= 0xc0 && Utf8.lower_cp cp <> cp)

(* Go's strings.TrimSpace. *)
let go_trim s =
  let n = String.length s in
  let rec start i =
    if i >= n then n
    else
      let c, l = Utf8.decode s i in
      if space_cp c then start (i + l) else i
  in
  let a = start 0 in
  let rec stop j =
    if j <= a then a
    else
      let p = Utf8.prev s j in
      let c, _ = Utf8.decode s p in
      if space_cp c then stop p else j
  in
  let b = stop n in
  if a = 0 && b = n then s else String.sub s a (b - a)

(* Without goldmark's trailing white space. *)
let rtrim s =
  let n = String.length s in
  let j = ref n in
  while !j > 0 && ascii_space s.[!j - 1] do
    decr j
  done;
  if !j = n then s else String.sub s 0 !j

let ascii_trim s =
  let n = String.length s in
  let i = ref 0 in
  while !i < n && ascii_space s.[!i] do
    incr i
  done;
  let j = ref n in
  while !j > !i && ascii_space s.[!j - 1] do
    decr j
  done;
  if !i = 0 && !j = n then s else String.sub s !i (!j - !i)

(* Go's printable runes: what %q shows as itself. *)
let printable cp =
  not
    ((cp >= 0x7f && cp <= 0xa0)
    || cp = 0xad || cp = 0x61c || cp = 0x1680 || cp = 0x180e
    || (cp >= 0x600 && cp <= 0x605)
    || (cp >= 0x2000 && cp <= 0x200f)
    || (cp >= 0x2028 && cp <= 0x202f)
    || (cp >= 0x205f && cp <= 0x206f)
    || cp = 0x3000
    || (cp >= 0xd800 && cp <= 0xdfff)
    || (cp >= 0xe000 && cp <= 0xf8ff)
    || cp = 0xfeff
    || (cp >= 0xfff9 && cp <= 0xfffb))

(* Go's %q of a string. *)
let go_quote s =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  let n = String.length s in
  let rec go i =
    if i < n then (
      let c = s.[i] in
      if Char.code c < 0x80 then begin
        (match c with
        | '"' -> Buffer.add_string b "\\\""
        | '\\' -> Buffer.add_string b "\\\\"
        | '\x07' -> Buffer.add_string b "\\a"
        | '\b' -> Buffer.add_string b "\\b"
        | '\x0c' -> Buffer.add_string b "\\f"
        | '\n' -> Buffer.add_string b "\\n"
        | '\r' -> Buffer.add_string b "\\r"
        | '\t' -> Buffer.add_string b "\\t"
        | '\x0b' -> Buffer.add_string b "\\v"
        | c when Char.code c < 0x20 || c = '\x7f' -> Printf.bprintf b "\\x%02x" (Char.code c)
        | c -> Buffer.add_char b c);
        go (i + 1)
      end
      else
        let cp, l = Utf8.decode s i in
        if cp = 0xfffd && l = 1 then Printf.bprintf b "\\x%02x" (Char.code c)
        else if printable cp then Buffer.add_substring b s i l
        else if cp < 0x10000 then Printf.bprintf b "\\u%04x" cp
        else Printf.bprintf b "\\U%08x" cp;
        go (i + l))
  in
  go 0;
  Buffer.add_char b '"';
  Buffer.contents b

(* ── Lines and front matter ── *)

let lines src =
  let src = Text.strip_bom src in
  let src = if String.contains src '\r' then Text.replace_all src ~sub:"\r\n" ~by:"\n" else src in
  Array.of_list (String.split_on_char '\n' src)

let front_matter (ls : string array) =
  let n = Array.length ls in
  if n = 0 || go_trim ls.(0) <> "---" then ([], 0, [])
  else
    let rec close i = if i >= n then -1 else if go_trim ls.(i) = "---" then i else close (i + 1) in
    let e = close 1 in
    if e < 0 then
      ( [],
        n,
        [
          {
            line = 1;
            message = "The front matter has no closing ---.";
            hint = "End the settings with a line of three hyphens.";
          };
        ] )
    else
      let seen = Hashtbl.create 8 in
      let problems = ref [] in
      for i = 1 to e - 1 do
        let l = ls.(i) in
        let key, value, ok =
          match String.index_opt l ':' with
          | Some k -> (String.sub l 0 k, String.sub l (k + 1) (String.length l - k - 1), true)
          | None -> (l, "", false)
        in
        let key = Utf8.lowercase (go_trim key) in
        if (not ok) || key = "" then
          begin if go_trim l <> "" then
            problems :=
              ({
                 line = i + 1;
                 message = Printf.sprintf "Front matter line %s is not key: value." (go_quote l);
                 hint = "Write each setting as key: value.";
               }
                : problem)
              :: !problems
          end
        else
          (* Go's strings.Trim with a double quote as the cutset: every quote at either end. *)
          let v = go_trim value in
          let a = ref 0 and b = ref (String.length v) in
          while !a < !b && v.[!a] = '"' do
            incr a
          done;
          while !b > !a && v.[!b - 1] = '"' do
            decr b
          done;
          Hashtbl.replace seen key { key; value = String.sub v !a (!b - !a); line = i + 1 }
      done;
      let settings =
        Hashtbl.fold (fun _ s acc -> s :: acc) seen []
        |> List.sort (fun (a : setting) (b : setting) -> compare a.line b.line)
      in
      (settings, e + 1, List.rev !problems)

let setting key settings = List.find_opt (fun (s : setting) -> s.key = key) settings

(* ── Typography ── *)

type quotes = {
  ldq : string;
  rdq : string;
  lsq : string;
  rsq : string;
  apos : string;
  endash : string;
  emdash : string;
  ellipsis : string;
  laq : string;
  raq : string;
}

let quotes lang =
  let base = match String.index_opt lang '-' with Some i -> String.sub lang 0 i | None -> lang in
  let q =
    {
      ldq = "\u{201C}";
      rdq = "\u{201D}";
      lsq = "\u{2018}";
      rsq = "\u{2019}";
      apos = "\u{2019}";
      endash = "\u{2013}";
      emdash = "\u{2014}";
      ellipsis = "\u{2026}";
      laq = "\u{AB}";
      raq = "\u{BB}";
    }
  in
  match base with
  | "de" | "cs" | "sk" | "da" ->
      { q with ldq = "\u{201E}"; rdq = "\u{201C}"; lsq = "\u{201A}"; rsq = "\u{2018}" }
  (* Narrow no-break spaces inside the guillemets, so a line never breaks inside them. *)
  | "fr" -> { q with ldq = "\u{AB}\u{202F}"; rdq = "\u{202F}\u{BB}" }
  | "pl" | "nl" | "hu" | "ro" -> { q with ldq = "\u{201E}"; rdq = "\u{201D}" }
  | _ -> q

let nbsp = "\u{A0}"

let units =
  [
    "\u{20AC}";
    "%";
    "\u{2030}";
    "$";
    "\u{A3}";
    "\u{A5}";
    "kg";
    "g";
    "km";
    "cm";
    "mm";
    "m";
    "ml";
    "l";
    "Uhr";
    "pm";
    "am";
    "Std.";
    "min";
    "h";
    "EUR";
    "USD";
    "GBP";
    "CHF";
  ]

let abbreviations = [ "\u{A7}"; "Nr."; "No."; "S."; "p."; "Abs."; "Art." ]

(* One tie rule: [at s i] is [Some (space, stop)] when a match starts at [i], the space to join at
   byte [space] and the match ending before [stop]. Matches do not overlap, as Go's
   ReplaceAllString finds them. *)
let tie_pass at s =
  let n = String.length s in
  let b = Buffer.create (n + 8) in
  let rec go i copied =
    if i >= n then Buffer.add_substring b s copied (n - copied)
    else
      match at s i with
      | Some (space, stop) ->
          Buffer.add_substring b s copied (space - copied);
          Buffer.add_string b nbsp;
          Buffer.add_substring b s (space + 1) (stop - space - 1);
          go stop stop
      | None -> go (i + 1) copied
  in
  go 0 0;
  Buffer.contents b

let cp_at s i = if i < String.length s then fst (Utf8.decode s i) else -1
let cp_len s i = snd (Utf8.decode s i)

(* A letter and a dot at [i]: where they end. *)
let letter_dot s i =
  if i < String.length s && is_letter (cp_at s i) then
    let e = i + cp_len s i in
    if e < String.length s && s.[e] = '.' then Some (e + 1) else None
  else None

let tie_rules =
  [
    (* (\d) (unit)([^\p{L}\d]|$) *)
    (fun s i ->
      let n = String.length s in
      if ascii_digit s.[i] && i + 2 < n && s.[i + 1] = ' ' then
        List.find_map
          (fun u ->
            let e = i + 2 + String.length u in
            if Text.at s (i + 2) u then
              if e >= n then Some (i + 1, e)
              else
                let c = cp_at s e in
                if is_letter c || (c >= 0x30 && c <= 0x39) then None
                else Some (i + 1, e + cp_len s e)
            else None)
          units
      else None);
    (* (^|[\s(])(\p{L}\.) (\p{L}\.) *)
    (fun s i ->
      let from q =
        match letter_dot s q with
        | Some e when e < String.length s && s.[e] = ' ' -> (
            match letter_dot s (e + 1) with Some stop -> Some (e, stop) | None -> None)
        | _ -> None
      in
      let at_start = if i = 0 then from 0 else None in
      match at_start with
      | Some _ as m -> m
      | None -> if re_space s.[i] || s.[i] = '(' then from (i + 1) else None);
    (* (§|Nr\.|No\.|S\.|p\.|Abs\.|Art\.) (\d) *)
    (fun s i ->
      let n = String.length s in
      match s.[i] with
      | '\xc2' | 'N' | 'S' | 'p' | 'A' ->
          List.find_map
            (fun a ->
              let e = i + String.length a in
              if Text.at s i a && e + 1 < n && s.[e] = ' ' && ascii_digit s.[e + 1] then
                Some (e, e + 2)
              else None)
            abbreviations
      | _ -> None);
    (* (^|\s)(\d{1,2}\.) (\p{Lu}) *)
    (fun s i ->
      let n = String.length s in
      let from q =
        let dot =
          if q + 2 < n && ascii_digit s.[q] && ascii_digit s.[q + 1] && s.[q + 2] = '.' then
            Some (q + 3)
          else if q + 1 < n && ascii_digit s.[q] && s.[q + 1] = '.' then Some (q + 2)
          else None
        in
        match dot with
        | Some e when e + 1 < n && s.[e] = ' ' && is_upper (cp_at s (e + 1)) ->
            Some (e, e + 1 + cp_len s (e + 1))
        | _ -> None
      in
      let at_start = if i = 0 then from 0 else None in
      match at_start with Some _ as m -> m | None -> if re_space s.[i] then from (i + 1) else None);
  ]

let tie s =
  if not (String.contains s ' ') then s
  else List.fold_left (fun s rule -> tie_pass rule s) s tie_rules

(* ── Inline Markdown ── *)

type ik =
  | Root
  | Txt of string
  | Typo of string
  | Brk
  | Emph of int
  | Lnk of string
  | Img of string * string
  | Auto of string * string
  | Code of string
  | Raw_html of string  (** as written *)
  | Check of bool
  | Fnref of string  (** the book's [[^id]] *)

type inode = {
  mutable ik : ik;
  mutable prev : inode option;
  mutable next : inode option;
  mutable first : inode option;
  mutable last : inode option;
  mutable parent : inode option;
}

let node ik = { ik; prev = None; next = None; first = None; last = None; parent = None }

let append parent c =
  c.parent <- Some parent;
  c.next <- None;
  c.prev <- parent.last;
  (match parent.last with Some l -> l.next <- Some c | None -> parent.first <- Some c);
  parent.last <- Some c

let unlink c =
  (match c.prev with
  | Some p -> p.next <- c.next
  | None -> ( match c.parent with Some par -> par.first <- c.next | None -> ()));
  (match c.next with
  | Some x -> x.prev <- c.prev
  | None -> ( match c.parent with Some par -> par.last <- c.prev | None -> ()));
  c.prev <- None;
  c.next <- None;
  c.parent <- None

let insert_after a c =
  c.parent <- a.parent;
  c.prev <- Some a;
  c.next <- a.next;
  (match a.next with
  | Some x -> x.prev <- Some c
  | None -> ( match a.parent with Some p -> p.last <- Some c | None -> ()));
  a.next <- Some c

let iter_children f nd =
  let rec go = function
    | Some c ->
        let nx = c.next in
        f c;
        go nx
    | None -> ()
  in
  go nd.first

type delim = {
  dnode : inode;
  dch : char;
  mutable count : int;
  orig : int;
  can_open : bool;
  can_close : bool;
  mutable dprev : delim option;
  mutable dnext : delim option;
}

type bracket = {
  bnode : inode;
  image : bool;
  mutable active : bool;
  bprev : bracket option;
  prev_delim : delim option;
  bpos : int;
  mutable bracket_after : bool;
}

let same a b = match (a, b) with None, None -> true | Some x, Some y -> x == y | _ -> false

(* Link targets and titles without their backslash escapes. *)
(* A character reference at [i] (the '&'), as CommonMark reads one: a named entity lfm knows,
   or a decimal or hex number; the text it stands for and the index after its ';'. *)
let entity s i =
  let n = String.length s in
  let rec semi k =
    if k >= n || k > i + 33 then None
    else if s.[k] = ';' then if k > i + 1 then Some k else None
    else if ascii_alnum s.[k] || (s.[k] = '#' && k = i + 1) then semi (k + 1)
    else None
  in
  match semi (i + 1) with
  | Some j ->
      let r = String.sub s i (j - i + 1) in
      let d = Lfm_html.Html.unescape r in
      if d <> r then Some (d, j + 1) else None
  | None -> None

let unescape s =
  if not (String.contains s '\\' || String.contains s '&') then s
  else
    let n = String.length s in
    let b = Buffer.create n in
    let rec go i =
      if i < n then
        if s.[i] = '\\' && i + 1 < n && ascii_punct s.[i + 1] then (
          Buffer.add_char b s.[i + 1];
          go (i + 2))
        else if s.[i] = '&' then (
          match entity s i with
          | Some (d, e) ->
              Buffer.add_string b d;
              go e
          | None ->
              Buffer.add_char b '&';
              go (i + 1))
        else (
          Buffer.add_char b s.[i];
          go (i + 1))
    in
    go 0;
    Buffer.contents b

let normalize_label l =
  String.split_on_char ' ' (String.map (fun c -> if ascii_space c then ' ' else c) l)
  |> List.filter (( <> ) "")
  |> String.concat " " |> Utf8.lowercase

let tag_name s i =
  let n = String.length s in
  if i < n && ascii_alpha s.[i] then (
    let j = ref (i + 1) in
    while !j < n && (ascii_alnum s.[!j] || s.[!j] = '-') do
      incr j
    done;
    Some !j)
  else None

let skip_ws s i =
  let n = String.length s in
  let j = ref i in
  while !j < n && re_space s.[!j] do
    incr j
  done;
  !j

(* An HTML open tag at [i] (the '<'): the index after its '>'. *)
let open_tag s i =
  let n = String.length s in
  match tag_name s (i + 1) with
  | None -> None
  | Some j ->
      let rec attrs j =
        let k = skip_ws s j in
        if k < n && s.[k] = '>' then Some (k + 1)
        else if k + 1 < n && s.[k] = '/' && s.[k + 1] = '>' then Some (k + 2)
        else if k = j then None
        else if k < n && (ascii_alpha s.[k] || s.[k] = '_' || s.[k] = ':') then begin
          let m = ref (k + 1) in
          while
            !m < n
            && (ascii_alnum s.[!m] || s.[!m] = '_' || s.[!m] = '.' || s.[!m] = ':' || s.[!m] = '-')
          do
            incr m
          done;
          let v = skip_ws s !m in
          if v < n && s.[v] = '=' then (
            let w = skip_ws s (v + 1) in
            if w >= n then None
            else if s.[w] = '"' || s.[w] = '\'' then
              match String.index_from_opt s (w + 1) s.[w] with
              | Some e -> attrs (e + 1)
              | None -> None
            else
              let e = ref w in
              while
                !e < n
                && not
                     (match s.[!e] with
                     | ' ' | '\t' | '\n' | '\r' | '\x0c' | '"' | '\'' | '=' | '<' | '>' | '`' ->
                         true
                     | _ -> false)
              do
                incr e
              done;
              if !e = w then None else attrs !e)
          else attrs !m
        end
        else None
      in
      attrs j

let close_tag s i =
  let n = String.length s in
  if i + 1 < n && s.[i + 1] = '/' then
    match tag_name s (i + 2) with
    | Some j ->
        let k = skip_ws s j in
        if k < n && s.[k] = '>' then Some (k + 1) else None
    | None -> None
  else None

type ictx = {
  q : quotes;
  refs : (string, string * string) Hashtbl.t;
  add : int -> string -> string -> unit;
  open_quotes : int array;
      (* single and double quotes opened and not closed: goldmark never resets them within one
         parse (its reset has the wrong signature), so they carry over from block to block *)
  book : bool;
      (* the book profile: [[^id]] is a footnote reference, and no straight quote is left: a quote
         before t, e, n or l opens, and one goldmark leaves straight opens at the start or after
         a space or an opening bracket, else closes *)
}

(* A footnote label from [j], after its [[^]: the index of its closing [']']. The label is not
   empty and holds no bracket or line break, so a scan never passes the next '['. *)
let note_label s j =
  let n = String.length s in
  let k = ref j in
  while !k < n && s.[!k] <> ']' && s.[!k] <> '[' && s.[!k] <> '\n' do
    incr k
  done;
  if !k > j && !k < n && s.[!k] = ']' then Some !k else None

(* One block's inline Markdown, its lines joined by '\n', as goldmark reads it with tables, task
   lists and the typographer. [task]: the text opens a list item, where [ ] and [x] are
   checkboxes. *)
let parse_inlines ?(task = false) cx s =
  let n = String.length s in
  let root = node Root in
  let buf = Buffer.create 64 in
  let flush () =
    if Buffer.length buf > 0 then begin
      append root (node (Txt (Buffer.contents buf)));
      Buffer.clear buf
    end
  in
  let add k =
    flush ();
    let nd = node k in
    append root nd;
    nd
  in
  let delims : delim option ref = ref None in
  let brackets : bracket option ref = ref None in
  let open_quotes = cx.open_quotes in
  (* Searches that failed from some point on fail from every later point too. *)
  let no_code = Hashtbl.create 4 in
  let no_end = Hashtbl.create 4 in
  let no_angle = ref 0 in
  let find_from key i sub =
    if Hashtbl.mem no_end key then None
    else
      match Text.find ~from:i s sub with
      | Some _ as r -> r
      | None ->
          Hashtbl.replace no_end key ();
          None
  in
  let i = ref 0 in
  let line_end = ref (-1) in
  if task && n >= 3 && s.[0] = '[' && (re_space s.[1] || s.[1] = 'x' || s.[1] = 'X') && s.[2] = ']'
  then begin
    ignore (add (Check (s.[1] = 'x' || s.[1] = 'X')));
    i := 3;
    while !i < n && re_space s.[!i] && s.[!i] <> '\n' do
      incr i
    done;
    if !i < n && s.[!i] = '\n' then incr i
  end;
  let before j = if j = 0 then 0x0a else fst (Utf8.decode s (Utf8.prev s j)) in
  let remove_delim d =
    (* A delimiter's text is set once, when it leaves the stack, not at every match. *)
    if d.count <> d.orig then d.dnode.ik <- Txt (String.make d.count d.dch);
    (match d.dprev with Some p -> p.dnext <- d.dnext | None -> ());
    match d.dnext with Some x -> x.dprev <- d.dprev | None -> delims := d.dprev
  in
  let process_emphasis bottom =
    let ob = Array.make 12 bottom in
    let closer =
      ref
        (match !delims with
        | None -> None
        | Some top when same (Some top) bottom -> None
        | Some top ->
            let rec down d =
              if same d.dprev bottom then d else match d.dprev with Some p -> down p | None -> d
            in
            Some (down top))
    in
    let continue = ref true in
    while !continue do
      match !closer with
      | None -> continue := false
      | Some cl when not cl.can_close -> closer := cl.dnext
      | Some cl -> (
          let ix =
            (if cl.dch = '*' then 0 else 6) + (if cl.can_open then 3 else 0) + (cl.orig mod 3)
          in
          let rec search op =
            match op with
            | Some o when (not (same op bottom)) && not (same op ob.(ix)) ->
                let odd =
                  (cl.can_open || o.can_close) && cl.orig mod 3 <> 0 && (o.orig + cl.orig) mod 3 = 0
                in
                if o.dch = cl.dch && o.can_open && not odd then Some o else search o.dprev
            | _ -> None
          in
          match search cl.dprev with
          | Some o ->
              let use = if cl.count >= 2 && o.count >= 2 then 2 else 1 in
              o.count <- o.count - use;
              cl.count <- cl.count - use;
              let em = node (Emph use) in
              let rec move = function
                | Some t when t != cl.dnode ->
                    let nx = t.next in
                    unlink t;
                    append em t;
                    move nx
                | _ -> ()
              in
              move o.dnode.next;
              insert_after o.dnode em;
              o.dnext <- Some cl;
              cl.dprev <- Some o;
              if o.count = 0 then begin
                unlink o.dnode;
                remove_delim o
              end;
              if cl.count = 0 then begin
                let nx = cl.dnext in
                unlink cl.dnode;
                remove_delim cl;
                closer := nx
              end
          | None ->
              let nx = cl.dnext in
              ob.(ix) <- cl.dprev;
              if not cl.can_open then remove_delim cl;
              closer := nx)
    done;
    let rec clear () =
      match !delims with
      | Some d when not (same (Some d) bottom) ->
          remove_delim d;
          clear ()
      | _ -> ()
    in
    clear ()
  in
  let lit c =
    Buffer.add_char buf c;
    incr i
  in
  let typo sub len =
    ignore (add (Typo sub));
    i := !i + len
  in
  (* [<dest> "title"] after '(' at [j]: (dest, title, index after ')'). *)
  let inline_link j =
    let skip k =
      let k = ref k in
      while !k < n && ascii_space s.[!k] do
        incr k
      done;
      !k
    in
    let k = skip j in
    if k < n && s.[k] = ')' then Some ("", "", k + 1)
    else
      let dest =
        if k < n && s.[k] = '<' then
          let rec go m =
            if m >= n || s.[m] = '\n' || m < !no_angle then (
              no_angle := max !no_angle m;
              None)
            else if s.[m] = '\\' && m + 1 < n && ascii_punct s.[m + 1] then go (m + 2)
            else if s.[m] = '>' then Some (unescape (String.sub s (k + 1) (m - k - 1)), m + 1)
            else go (m + 1)
          in
          go (k + 1)
        else
          let rec go m opened =
            if m >= n then m
            else if s.[m] = '\\' && m + 1 < n && ascii_punct s.[m + 1] then go (m + 2) opened
            else if s.[m] = '(' then if opened >= 32 then k else go (m + 1) (opened + 1)
            else if s.[m] = ')' then if opened = 0 then m else go (m + 1) (opened - 1)
            else if ascii_space s.[m] then m
            else go (m + 1) opened
          in
          let e = go k 0 in
          if e = k then None else Some (unescape (String.sub s k (e - k)), e)
      in
      match dest with
      | None -> None
      | Some (dest, e) -> (
          let k = skip e in
          if k < n && s.[k] = ')' then Some (dest, "", k + 1)
          else if k >= n || not (s.[k] = '"' || s.[k] = '\'' || s.[k] = '(') then None
          else
            let closer = if s.[k] = '(' then ')' else s.[k] in
            let rec go m =
              if m >= n || Hashtbl.mem no_end (String.make 1 closer) then (
                Hashtbl.replace no_end (String.make 1 closer) ();
                None)
              else if s.[m] = '\\' && m + 1 < n && ascii_punct s.[m + 1] then go (m + 2)
              else if s.[m] = closer then Some m
              else go (m + 1)
            in
            match go (k + 1) with
            | None -> None
            | Some m ->
                let title = unescape (String.sub s (k + 1) (m - k - 1)) in
                let e = skip (m + 1) in
                if e < n && s.[e] = ')' then Some (dest, title, e + 1) else None)
  in
  (* A link label [..] at [j]: its text and the index after it. *)
  let link_label j =
    if j < n && s.[j] = '[' then
      let rec go m =
        if m >= n || m - j > 1000 then None
        else if s.[m] = '\\' && m + 1 < n && ascii_punct s.[m + 1] then go (m + 2)
        else if s.[m] = '[' then None
        else if s.[m] = ']' then Some (String.sub s (j + 1) (m - j - 1), m + 1)
        else go (m + 1)
      in
      go (j + 1)
    else None
  in
  let close_bracket () =
    let st = !i in
    match !brackets with
    | None -> lit ']'
    | Some b when not b.active ->
        brackets := b.bprev;
        lit ']'
    | Some b -> (
        let found =
          match if st + 1 < n && s.[st + 1] = '(' then inline_link (st + 2) else None with
          | Some _ as r -> r
          | None -> (
              let text =
                if st - b.bpos > 1000 then None else Some (String.sub s b.bpos (st - b.bpos))
              in
              let label, e =
                match link_label (st + 1) with
                | Some (l, e) when l <> "" -> (Some l, e)
                | Some (_, e) -> ((if b.bracket_after then None else text), e)
                | None -> ((if b.bracket_after then None else text), st + 1)
              in
              match label with
              | Some l -> (
                  match Hashtbl.find_opt cx.refs (normalize_label l) with
                  | Some (d, t) -> Some (d, t, e)
                  | None -> None)
              | None -> None)
        in
        match found with
        | Some (dest, title, e) ->
            flush ();
            let nd = node (if b.image then Img (dest, title) else Lnk dest) in
            let rec move = function
              | Some t ->
                  let nx = t.next in
                  unlink t;
                  append nd t;
                  move nx
              | None -> ()
            in
            move b.bnode.next;
            append root nd;
            process_emphasis b.prev_delim;
            brackets := b.bprev;
            unlink b.bnode;
            if not b.image then begin
              let rec off = function
                | Some x ->
                    if not x.image then x.active <- false;
                    off x.bprev
                | None -> ()
              in
              off !brackets
            end;
            i := e
        | None ->
            brackets := b.bprev;
            lit ']')
  in
  let push_bracket image =
    let st = !i in
    let len = if image then 2 else 1 in
    let nd = add (Txt (String.sub s st len)) in
    (match !brackets with Some b -> b.bracket_after <- true | None -> ());
    brackets :=
      Some
        {
          bnode = nd;
          image;
          active = true;
          bprev = !brackets;
          prev_delim = !delims;
          bpos = st + len;
          bracket_after = false;
        };
    i := st + len
  in
  let delim_run c =
    let st = !i in
    let j = ref st in
    while !j < n && s.[!j] = c do
      incr j
    done;
    let cnt = !j - st in
    let b = before st in
    let a = if !j < n then fst (Utf8.decode s !j) else 0x20 in
    let bw = space_cp b and bp = punct_or_symbol b in
    let aw = space_cp a and ap = punct_or_symbol a in
    let left = (not aw) && ((not ap) || bw || bp) in
    let right = (not bw) && ((not bp) || aw || ap) in
    let can_open, can_close =
      if c = '_' then (left && ((not right) || bp), right && ((not left) || ap)) else (left, right)
    in
    let nd = add (Txt (String.sub s st cnt)) in
    let d =
      {
        dnode = nd;
        dch = c;
        count = cnt;
        orig = cnt;
        can_open;
        can_close;
        dprev = !delims;
        dnext = None;
      }
    in
    (match !delims with Some p -> p.dnext <- Some d | None -> ());
    delims := Some d;
    i := !j
  in
  let code_span () =
    let st = !i in
    let j = ref st in
    while !j < n && s.[!j] = '`' do
      incr j
    done;
    let k = !j - st in
    let rec find p =
      match String.index_from_opt s p '`' with
      | None -> None
      | Some q ->
          let r = ref q in
          while !r < n && s.[!r] = '`' do
            incr r
          done;
          if !r - q = k then Some q else find !r
    in
    let found = if Hashtbl.mem no_code k || !j >= n then None else find !j in
    match found with
    | None ->
        Hashtbl.replace no_code k ();
        Buffer.add_string buf (String.sub s st k);
        i := !j
    | Some q ->
        let c = String.map (fun c -> if c = '\n' then ' ' else c) (String.sub s !j (q - !j)) in
        let len = String.length c in
        let c =
          if len >= 2 && c.[0] = ' ' && c.[len - 1] = ' ' && not (String.for_all (( = ) ' ') c) then
            String.sub c 1 (len - 2)
          else c
        in
        ignore (add (Code c));
        i := q + k
  in
  let autolink st =
    (* <scheme:...> *)
    let scheme =
      if st + 1 < n && ascii_alpha s.[st + 1] then (
        let j = ref (st + 2) in
        while
          !j < n
          && (ascii_alnum s.[!j] || s.[!j] = '+' || s.[!j] = '.' || s.[!j] = '-')
          && !j - st - 1 <= 32
        do
          incr j
        done;
        let len = !j - st - 1 in
        if len >= 2 && len <= 32 && !j < n && s.[!j] = ':' then (
          let e = ref (!j + 1) in
          while !e < n && s.[!e] <> '>' && s.[!e] <> '<' && Char.code s.[!e] > 0x20 do
            incr e
          done;
          if !e < n && s.[!e] = '>' then
            let u = String.sub s (st + 1) (!e - st - 1) in
            Some (u, u, !e + 1)
          else None)
        else None)
      else None
    in
    match scheme with
    | Some _ as r -> r
    | None -> (
        let local c = ascii_alnum c || String.contains ".!#$%&'*+/=?^_`{|}~-" c in
        let j = ref (st + 1) in
        while !j < n && local s.[!j] do
          incr j
        done;
        if !j = st + 1 || !j >= n || s.[!j] <> '@' then None
        else
          let rec labels k =
            (* one label: [a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])? *)
            if k < n && ascii_alnum s.[k] then (
              let m = ref (k + 1) in
              while !m < n && (ascii_alnum s.[!m] || s.[!m] = '-') && !m - k < 63 do
                incr m
              done;
              if s.[!m - 1] = '-' then None
              else if !m < n && s.[!m] = '.' then labels (!m + 1)
              else Some !m)
            else None
          in
          match labels (!j + 1) with
          | Some e when e < n && s.[e] = '>' ->
              let a = String.sub s (st + 1) (e - st - 1) in
              Some ("mailto:" ^ a, a, e + 1)
          | _ -> None)
  in
  let raw_html st =
    let at sub = Text.at s st sub in
    if at "<!-->" then Some (st + 5)
    else if at "<!--->" then Some (st + 6)
    else if at "<!--" then Option.map (fun e -> e + 3) (find_from "-->" (st + 4) "-->")
    else if at "<?" then Option.map (fun e -> e + 2) (find_from "?>" (st + 2) "?>")
    else if at "<![CDATA[" then Option.map (fun e -> e + 3) (find_from "]]>" (st + 9) "]]>")
    else if st + 2 < n && s.[st + 1] = '!' && ascii_alpha s.[st + 2] then
      Option.map (fun e -> e + 1) (find_from ">" (st + 2) ">")
    else match close_tag s st with Some _ as r -> r | None -> open_tag s st
  in
  let angle () =
    let st = !i in
    match autolink st with
    | Some (url, label, e) ->
        ignore (add (Auto (url, label)));
        i := e
    | None -> (
        match raw_html st with
        | Some e ->
            ignore (add (Raw_html (String.sub s st (e - st))));
            i := e
        | None -> if st + 1 < n && s.[st + 1] = '<' then typo cx.q.laq 2 else lit '<')
  in
  (* goldmark's typographer on a quote, special cases and all. *)
  let quote c =
    let st = !i in
    (if !line_end < st then
       line_end := match String.index_from_opt s st '\n' with Some e -> e | None -> n);
    let e = !line_end in
    let llen = e - st + if e < n then 1 else 0 in
    let lb k = if st + k < n then s.[st + k] else '\n' in
    let rune k = if st + k < n then fst (Utf8.decode s (st + k)) else 0x0a in
    let bf = before st in
    let j = ref st in
    while !j < e && s.[!j] = c do
      incr j
    done;
    let a = if !j < e then fst (Utf8.decode s !j) else if e < n then 0x0a else 0x20 in
    let bw = space_cp bf and bp = punct_or_symbol bf in
    let aw = space_cp a and ap = punct_or_symbol a in
    let can_open = (not aw) && ((not ap) || bw || bp) in
    let can_close = (not bw) && ((not bp) || aw || ap) in
    let closes =
      (can_close && not can_open)
      || can_close && can_open && llen > 1
         && is_punct (rune 1)
         && (llen = 2 || ascii_punct (lb 2) || ascii_space (lb 2))
    in
    let emit sub = typo sub 1 in
    (* What the book sets where goldmark leaves the quote straight. *)
    let straight () =
      if not cx.book then lit c
      else
        let k = if c = '"' then 1 else 0 in
        let opens =
          st = 0 || match s.[st - 1] with ' ' | '\t' | '\n' | '(' | '[' -> true | _ -> false
        in
        if opens then begin
          open_quotes.(k) <- open_quotes.(k) + 1;
          emit (if c = '"' then cx.q.ldq else cx.q.lsq)
        end
        else emit (if c = '"' then cx.q.rdq else cx.q.rsq)
    in
    if c = '\'' then
      begin if
        can_open && (not can_close) && llen > 3
        && ascii_digit (lb 1)
        && ascii_digit (lb 2)
        && lb 3 = 's'
        &&
        let after = if llen > 4 then rune 4 else 0x20 in
        space_cp after || punct_or_symbol after
      then emit cx.q.apos
      else if
        (not cx.book) && llen > 1
        && (is_punct bf || space_cp bf)
        && match lb 1 with 't' | 'e' | 'n' | 'l' -> true | _ -> false
      then emit cx.q.apos
      else if llen > 1 && (is_digit bf || is_letter bf) && is_letter (rune 1) then emit cx.q.apos
      else if can_open && not can_close then begin
        let right =
          llen > 1
          && (match lb 1 with 's' | 'm' | 't' | 'd' -> true | _ -> false)
          && (llen < 3 || ascii_punct (lb 2) || ascii_space (lb 2))
          || llen > 2
             && ((lb 1 = 'v' && lb 2 = 'e')
                || (lb 1 = 'l' && lb 2 = 'l')
                || (lb 1 = 'r' && lb 2 = 'e'))
             && (llen < 4 || ascii_punct (lb 3) || ascii_space (lb 3))
        in
        if right then emit cx.q.rsq
        else begin
          open_quotes.(0) <- open_quotes.(0) + 1;
          emit cx.q.lsq
        end
      end
        (* goldmark's test for a plural possessive holds for any quote two bytes from the line's
           end whose next character is not a digit. *)
      else if llen > 2 && not (is_digit (rune 1)) then emit cx.q.rsq
      else if open_quotes.(0) > 0 && closes then begin
        open_quotes.(0) <- open_quotes.(0) - 1;
        emit cx.q.rsq
      end
      else straight ()
      end
    else if can_open && not can_close then begin
      open_quotes.(1) <- open_quotes.(1) + 1;
      emit cx.q.ldq
    end
    else if open_quotes.(1) > 0 && closes then
      if llen > 1 && lb 1 = '"' && is_digit bf then straight ()
      else begin
        open_quotes.(1) <- open_quotes.(1) - 1;
        emit cx.q.rdq
      end
    else straight ()
  in
  let special = function
    | '\n' | '\\' | '`' | '*' | '_' | '[' | '!' | ']' | '<' | '"' | '\'' | '-' | '.' | '>' | '&' ->
        true
    | _ -> false
  in
  while !i < n do
    match s.[!i] with
    | '\n' ->
        ignore (add Brk);
        incr i
    | '\\' ->
        if !i + 1 < n && ascii_punct s.[!i + 1] then begin
          Buffer.add_char buf s.[!i + 1];
          i := !i + 2
        end
        else lit '\\'
    | '&' -> (
        match entity s !i with
        | Some (d, e) ->
            Buffer.add_string buf d;
            i := e
        | None -> lit '&')
    | '`' -> code_span ()
    | ('*' | '_') as c -> delim_run c
    | '[' when cx.book && !i + 1 < n && s.[!i + 1] = '^' -> (
        match note_label s (!i + 2) with
        | Some e ->
            ignore (add (Fnref (String.sub s (!i + 2) (e - !i - 2))));
            i := e + 1
        | None -> push_bracket false)
    | '[' -> push_bracket false
    | '!'
      when !i + 1 < n
           && s.[!i + 1] = '['
           && not (cx.book && !i + 2 < n && s.[!i + 2] = '^' && note_label s (!i + 3) <> None) ->
        push_bracket true
    | ']' -> close_bracket ()
    | '<' -> angle ()
    | ('"' | '\'') as c -> quote c
    | '-' ->
        if !i + 2 < n && s.[!i + 1] = '-' && s.[!i + 2] = '-' then typo cx.q.emdash 3
        else if !i + 1 < n && s.[!i + 1] = '-' then typo cx.q.endash 2
        else lit '-'
    | '.' ->
        if !i + 2 < n && s.[!i + 1] = '.' && s.[!i + 2] = '.' then typo cx.q.ellipsis 3 else lit '.'
    | '>' -> if !i + 1 < n && s.[!i + 1] = '>' then typo cx.q.raq 2 else lit '>'
    | _ ->
        let j = ref (!i + 1) in
        while !j < n && not (special s.[!j]) do
          incr j
        done;
        Buffer.add_substring buf s !i (!j - !i);
        i := !j
  done;
  flush ();
  process_emphasis None;
  root

(* Neighbouring runs of one look as one. *)
let merge rs =
  let rec go acc = function
    | [] -> List.rev acc
    | x :: rest when x.break -> go (x :: acc) rest
    | x :: rest ->
        let rec take b = function
          | y :: more
            when (not y.break) && y.bold = x.bold && y.italic = x.italic && y.link = x.link
                 && y.fill = x.fill ->
              Buffer.add_string b y.text;
              take b more
          | more -> more
        in
        let b = Buffer.create (String.length x.text) in
        Buffer.add_string b x.text;
        let more = take b rest in
        go ({ x with text = Buffer.contents b } :: acc) more
  in
  go [] rs

let fields rs =
  List.concat_map
    (fun x ->
      if x.break || not (Text.contains x.text "==") then [ x ]
      else
        let s = x.text in
        let n = String.length s in
        let out = ref [] in
        let piece a b fill =
          if b > a then out := { x with text = String.sub s a (b - a); fill } :: !out
        in
        let rec go i copied =
          if i + 1 >= n then piece copied n x.fill
          else if s.[i] = '=' && s.[i + 1] = '=' then begin
            let j = ref (i + 2) in
            while !j < n && s.[!j] <> '=' && s.[!j] <> '\n' do
              incr j
            done;
            if !j > i + 2 && !j + 1 < n && s.[!j] = '=' && s.[!j + 1] = '=' then begin
              piece copied i x.fill;
              piece (i + 2) !j true;
              go (!j + 2) (!j + 2)
            end
            else go (if !j > i + 2 then !j else i + 1) copied
          end
          else go (i + 1) copied
        in
        go 0 0;
        List.rev !out)
    rs

let plain rs =
  let b = Buffer.create 64 in
  List.iter
    (fun x ->
      if x.break then Buffer.add_char b '\n';
      Buffer.add_string b x.text)
    rs;
  Buffer.contents b

(* The runs of a parsed block, problems reported at [line]. *)
let runs cx root line =
  let out = ref [] in
  let rec walk nd style =
    iter_children
      (fun c ->
        match c.ik with
        | Txt t | Typo t | Code t -> out := { style with text = t } :: !out
        | Brk -> out := line_break :: !out
        | Emph lv ->
            walk c (if lv >= 2 then { style with bold = true } else { style with italic = true })
        | Lnk d -> walk c { style with link = (if d = "" then None else Some d) }
        | Auto (u, l) -> out := { style with link = Some u; text = l } :: !out
        | Check _ | Fnref _ | Root -> ()
        | Img _ ->
            cx.add line "Images go on a line of their own."
              "Put the image in its own paragraph; text flows above and below it."
        | Raw_html _ ->
            cx.add line "Raw HTML does not reach Office, Google or Apple apps."
              "Use Markdown: **bold**, *italic*, [link](https://\u{2026}).")
      nd
  in
  walk root (run "");
  List.rev !out |> merge
  |> List.filter (fun r -> r.break || r.text <> "")
  |> fields
  |> List.map (fun r -> if r.break then r else { r with text = tie r.text })

(* The text an image's alt holds. *)
let rec node_text nd =
  let b = Buffer.create 32 in
  iter_children
    (fun c ->
      match c.ik with
      | Txt t | Typo t | Code t -> Buffer.add_string b t
      | Auto _ | Brk | Check _ | Raw_html _ | Fnref _ | Root -> ()
      | Emph _ | Lnk _ | Img _ -> Buffer.add_string b (node_text c))
    nd;
  Buffer.contents b

(* ── Blocks of one Markdown chunk ── *)

type bk =
  | Doc
  | Quote
  | Lst of { ordered : bool; mark : char }
  | Item of { width : int }
  | Para_b
  | Setext of int
  | Heading_b of int * string
  | Hr of char
  | Fence of { fch : char; flen : int; findent : int }
  | Icode
  | Html_b of int
  | Footdef of string * string  (** the book's [[^id]: text], on one line *)

type bn = {
  mutable bk : bk;
  bline : int;
  mutable kids : bn list; (* newest first *)
  mutable blines : (string * int) list; (* newest first *)
  mutable defs : int list; (* lines of the link reference definitions taken from a paragraph *)
  mutable opened : bool;
  bparent : bn option;
}

(* Tabs in the indentation and markers at a line's start, as spaces to the next multiple of four. *)
let expand_tabs s =
  if not (String.contains s '\t') then s
  else
    let n = String.length s in
    let rec stop i =
      if
        i < n
        &&
        match s.[i] with
        | ' ' | '\t' | '>' | '-' | '+' | '*' | '.' | ')' | '0' .. '9' -> true
        | _ -> false
      then stop (i + 1)
      else i
    in
    let p = stop 0 in
    if not (String.contains (String.sub s 0 p) '\t') then s
    else
      let b = Buffer.create (n + 8) in
      let col = ref 0 in
      for i = 0 to p - 1 do
        if s.[i] = '\t' then begin
          let w = 4 - (!col mod 4) in
          Buffer.add_string b (String.make w ' ');
          col := !col + w
        end
        else begin
          Buffer.add_char b s.[i];
          incr col
        end
      done;
      Buffer.add_substring b s p (n - p);
      Buffer.contents b

let blank_from s i =
  let n = String.length s in
  let rec go i = i >= n || ((s.[i] = ' ' || s.[i] = '\t') && go (i + 1)) in
  go i

let atx s i =
  let n = String.length s in
  let j = ref i in
  while !j < n && s.[!j] = '#' do
    incr j
  done;
  let lv = !j - i in
  if lv < 1 || lv > 6 || (!j < n && s.[!j] <> ' ' && s.[!j] <> '\t') then None
  else
    let c = String.trim (String.sub s !j (n - !j)) in
    let k = ref (String.length c) in
    while !k > 0 && c.[!k - 1] = '#' do
      decr k
    done;
    let c =
      if !k = String.length c then c
      else if !k = 0 then ""
      else if c.[!k - 1] = ' ' || c.[!k - 1] = '\t' then String.trim (String.sub c 0 !k)
      else c
    in
    Some (lv, c)

let fence_open s i =
  let n = String.length s in
  if i < n && (s.[i] = '`' || s.[i] = '~') then (
    let c = s.[i] in
    let j = ref i in
    while !j < n && s.[!j] = c do
      incr j
    done;
    let len = !j - i in
    if len >= 3 && (c = '~' || String.index_from_opt s !j '`' = None) then Some (c, len) else None)
  else None

let closing_fence s i c len =
  let n = String.length s in
  let j = ref i in
  while !j < n && s.[!j] = c do
    incr j
  done;
  !j - i >= len && blank_from s !j

let thematic s i =
  let n = String.length s in
  if i >= n then None
  else
    let c = s.[i] in
    if c <> '*' && c <> '-' && c <> '_' then None
    else
      let count = ref 0 in
      let ok = ref true in
      for k = i to n - 1 do
        if s.[k] = c then incr count else if s.[k] <> ' ' && s.[k] <> '\t' then ok := false
      done;
      if !ok && !count >= 3 then Some c else None

let setext_line s i =
  let n = String.length s in
  if i >= n || (s.[i] <> '=' && s.[i] <> '-') then None
  else
    let c = s.[i] in
    let j = ref i in
    while !j < n && s.[!j] = c do
      incr j
    done;
    if blank_from s !j then Some (if c = '=' then 1 else 2) else None

let block_tags =
  [
    "address";
    "article";
    "aside";
    "base";
    "basefont";
    "blockquote";
    "body";
    "caption";
    "center";
    "col";
    "colgroup";
    "dd";
    "details";
    "dialog";
    "dir";
    "div";
    "dl";
    "dt";
    "fieldset";
    "figcaption";
    "figure";
    "footer";
    "form";
    "frame";
    "frameset";
    "h1";
    "h2";
    "h3";
    "h4";
    "h5";
    "h6";
    "head";
    "header";
    "hr";
    "html";
    "iframe";
    "legend";
    "li";
    "link";
    "main";
    "menu";
    "menuitem";
    "nav";
    "noframes";
    "ol";
    "optgroup";
    "option";
    "p";
    "param";
    "search";
    "section";
    "summary";
    "table";
    "tbody";
    "td";
    "tfoot";
    "th";
    "thead";
    "title";
    "tr";
    "track";
    "ul";
  ]

let raw_tags = [ "script"; "pre"; "style"; "textarea" ]

let html_start s i ~seven =
  let n = String.length s in
  if i >= n || s.[i] <> '<' then None
  else
    let at p = Text.at_ci s i p in
    let ends j = j >= n || s.[j] = ' ' || s.[j] = '\t' || s.[j] = '>' in
    if List.exists (fun t -> at ("<" ^ t) && ends (i + 1 + String.length t)) raw_tags then Some 1
    else if at "<!--" then Some 2
    else if at "<?" then Some 3
    else if i + 2 < n && s.[i + 1] = '!' && ascii_alpha s.[i + 2] then Some 4
    else if at "<![CDATA[" then Some 5
    else
      let j = if i + 1 < n && s.[i + 1] = '/' then i + 2 else i + 1 in
      let k = ref j in
      while !k < n && ascii_alnum s.[!k] do
        incr k
      done;
      let name = String.lowercase_ascii (String.sub s j (!k - j)) in
      if
        name <> "" && List.mem name block_tags
        && (ends !k || (s.[!k] = '/' && !k + 1 < n && s.[!k + 1] = '>'))
      then Some 6
      else if
        seven
        && (not (List.mem name raw_tags))
        &&
        match open_tag s i with
        | Some e -> blank_from s e
        | None -> ( match close_tag s i with Some e -> blank_from s e | None -> false)
      then Some 7
      else None

let html_ends kind rest =
  match kind with
  | 1 ->
      let low = String.lowercase_ascii rest in
      List.exists (fun t -> Text.contains low ("</" ^ t ^ ">")) raw_tags
  | 2 -> Text.contains rest "-->"
  | 3 -> Text.contains rest "?>"
  | 4 -> String.contains rest '>'
  | 5 -> Text.contains rest "]]>"
  | _ -> false

(* A list marker at [i]: ordered, its character (bullet or delimiter), its start number and
   length. *)
let list_marker s i ~interrupt =
  let n = String.length s in
  let m =
    match s.[i] with
    | ('-' | '+' | '*') as c -> Some (false, c, 1, 1)
    | '0' .. '9' ->
        let j = ref i in
        while !j < n && ascii_digit s.[!j] && !j - i < 10 do
          incr j
        done;
        let len = !j - i in
        if len <= 9 && !j < n && (s.[!j] = '.' || s.[!j] = ')') then
          Some (true, s.[!j], int_of_string (String.sub s i len), len + 1)
        else None
    | _ -> None
  in
  match m with
  | Some (ordered, _, start, len)
    when (i + len >= n || s.[i + len] = ' ' || s.[i + len] = '\t')
         && not (interrupt && ((ordered && start <> 1) || blank_from s (i + len))) ->
      m
  | _ -> None

(* A link reference definition on one line: [label]: dest "title". *)
let refdef l =
  let n = String.length l in
  if n = 0 || l.[0] <> '[' then None
  else
    let rec label j =
      if j >= n || j > 1000 then None
      else if l.[j] = '\\' && j + 1 < n then label (j + 2)
      else if l.[j] = '[' then None
      else if l.[j] = ']' then Some j
      else label (j + 1)
    in
    match label 1 with
    | Some j when j + 1 < n && l.[j + 1] = ':' && String.trim (String.sub l 1 (j - 1)) <> "" -> (
        let lbl = String.sub l 1 (j - 1) in
        let k = skip_ws l (j + 2) in
        let dest =
          if k < n && l.[k] = '<' then
            match String.index_from_opt l k '>' with
            | Some e -> Some (String.sub l (k + 1) (e - k - 1), e + 1)
            | None -> None
          else
            let e = ref k in
            while !e < n && not (ascii_space l.[!e]) do
              incr e
            done;
            if !e = k then None else Some (String.sub l k (!e - k), !e)
        in
        match dest with
        | None -> None
        | Some (d, e) -> (
            let t = skip_ws l e in
            if t >= n then Some (lbl, unescape d, None)
            else if t = e then None
            else
              let c = l.[t] in
              if c <> '"' && c <> '\'' && c <> '(' then None
              else
                let closer = if c = '(' then ')' else c in
                match String.index_from_opt l (t + 1) closer with
                | Some m when blank_from l (m + 1) ->
                    Some (lbl, unescape d, Some (unescape (String.sub l (t + 1) (m - t - 1))))
                | _ -> None))
    | _ -> None

let delimiter_row l =
  if
    String.for_all (fun c -> ascii_space c || c = '-' || c = '|' || c = ':') l
    && not (String.for_all (( = ) '-') l)
  then
    let cols = String.split_on_char '|' l in
    let blank c = String.for_all ascii_space c in
    let cols = match cols with c :: rest when blank c -> rest | cols -> cols in
    let cols = match List.rev cols with c :: rest when blank c -> List.rev rest | _ -> cols in
    let align c =
      let c = ascii_trim c in
      let n = String.length c in
      let dashes a b = b > a && String.for_all (( = ) '-') (String.sub c a (b - a)) in
      if n = 0 then None
      else if c.[0] = ':' && c.[n - 1] = ':' && n >= 3 && dashes 1 (n - 1) then Some (Some Center)
      else if c.[0] = ':' && dashes 1 n then Some (Some Left)
      else if c.[n - 1] = ':' && dashes 0 (n - 1) then Some (Some Right)
      else if dashes 0 n then Some None
      else None
    in
    let aligns = List.map align cols in
    if cols = [] || List.mem None aligns then None else Some (List.map Option.get aligns)
  else None

(* A table row's cells as goldmark splits them: outer pipes dropped, escaped pipes kept. *)
let row_cells l =
  let s = ascii_trim l in
  let n = String.length s in
  let pos = if n > 0 && s.[0] = '|' then 1 else 0 in
  let limit = if n > 0 && s.[n - 1] = '|' then n - 1 else n in
  let rec go pos acc =
    if pos >= limit then List.rev acc
    else
      let c = ref pos in
      while !c < limit && not (s.[!c] = '|' && (!c = 0 || s.[!c - 1] <> '\\')) do
        incr c
      done;
      go (!c + 1) (ascii_trim (String.sub s pos (!c - pos)) :: acc)
  in
  go pos []

(* A paragraph's lines before a table, and the table: header line, alignments, header cells and
   rows. *)
let split_table ls =
  let arr = Array.of_list ls in
  let m = Array.length arr in
  let rec find i =
    if i >= m then None
    else
      match delimiter_row (fst arr.(i)) with
      | None -> find (i + 1)
      | Some aligns ->
          let head = row_cells (fst arr.(i - 1)) in
          (* A short header is padded, as every row; only a longer one is no header. *)
          if List.length head > List.length aligns then None
          else
            let w = List.length aligns in
            let pad cells =
              let a = Array.of_list cells in
              List.init w (fun c -> if c < Array.length a then a.(c) else "")
            in
            let head = pad head in
            let rows = List.init (m - i - 1) (fun k -> pad (row_cells (fst arr.(i + 1 + k)))) in
            Some (i - 1, (snd arr.(i - 1), aligns, head, rows))
  in
  if m < 2 then (ls, None)
  else
    match find 1 with
    | None -> (ls, None)
    | Some (k, t) -> (Array.to_list (Array.sub arr 0 k), Some t)

let can_contain parent child =
  match (parent, child) with
  | (Doc | Quote | Item _), Item _ -> false
  | (Doc | Quote | Item _), _ -> true
  | Lst _, Item _ -> true
  | _ -> false

(* A footnote definition [[^id]: text] at [i]: its label and text. *)
let footdef s i =
  if Text.at s i "[^" then
    match note_label s (i + 2) with
    | Some e when e + 1 < String.length s && s.[e + 1] = ':' ->
        Some
          ( String.sub s (i + 2) (e - i - 2),
            String.trim (String.sub s (e + 2) (String.length s - e - 2)) )
    | _ -> None
  else None

(* The block tree of lines read with CommonMark's two passes; [refs] collects the chunk's link
   reference definitions. The book profile reads no indented code, HTML blocks or setext
   headings (a line of [---] under a paragraph is a scene break), and takes footnote
   definitions. *)
let parse_chunk ?(book = false) (src : string array) first refs =
  let doc =
    { bk = Doc; bline = first; kids = []; blines = []; defs = []; opened = true; bparent = None }
  in
  let last_open nd = match nd.kids with k :: _ when k.opened -> Some k | _ -> None in
  let rec deepest nd = match last_open nd with Some k -> deepest k | None -> nd in
  let finalize nd =
    if nd.opened then begin
      nd.opened <- false;
      match nd.bk with
      | Para_b ->
          let rec strip = function
            | (l, _) :: rest as all -> (
                (* A title may stand on the line after the target. *)
                let def, rest =
                  match (refdef l, rest) with
                  | Some (lbl, d, None), (next, _) :: more -> (
                      match refdef (l ^ " " ^ next) with
                      | Some (_, _, (Some _ as t)) -> (Some (lbl, d, t), more)
                      | _ -> (Some (lbl, d, None), rest))
                  | def, _ -> (def, rest)
                in
                match def with
                | Some (lbl, d, t) ->
                    nd.defs <- snd (List.hd all) :: nd.defs;
                    let key = normalize_label lbl in
                    if not (Hashtbl.mem refs key) then
                      Hashtbl.replace refs key (d, Option.value t ~default:"");
                    strip rest
                | None -> all)
            | [] -> []
          in
          nd.blines <- List.rev (strip (List.rev nd.blines))
      | _ -> ()
    end
  in
  let rec close_from nd =
    (match last_open nd with Some k -> close_from k | None -> ());
    finalize nd
  in
  Array.iteri
    (fun li raw ->
      let s = expand_tabs raw in
      let lnum = first + li in
      let n = String.length s in
      let off = ref 0 in
      (* The first non-space at or after [off]: unchanged while [off] has not passed it. *)
      let ns = ref (-1) in
      let nonspace () =
        if !ns < !off then begin
          let i = ref !off in
          while !i < n && s.[!i] = ' ' do
            incr i
          done;
          ns := !i
        end;
        !ns
      in
      let container = ref doc in
      let line_done = ref false in
      let rec walk () =
        match last_open !container with
        | None -> ()
        | Some k ->
            let nn = nonspace () in
            let ind = nn - !off in
            let blank = blank_from s nn in
            let matched =
              match k.bk with
              | Quote ->
                  if ind <= 3 && nn < n && s.[nn] = '>' then begin
                    off := nn + 1;
                    if !off < n && s.[!off] = ' ' then incr off;
                    true
                  end
                  else false
              | Item { width } ->
                  if blank then
                    if k.kids = [] then false
                    else begin
                      off := nn;
                      true
                    end
                  else if ind >= width then begin
                    off := !off + width;
                    true
                  end
                  else false
              | Lst _ -> true
              | Fence { fch; flen; findent } ->
                  if ind <= 3 && nn < n && s.[nn] = fch && closing_fence s nn fch flen then begin
                    close_from k;
                    line_done := true;
                    false
                  end
                  else begin
                    let r = ref findent in
                    while !r > 0 && !off < n && s.[!off] = ' ' do
                      incr off;
                      decr r
                    done;
                    true
                  end
              | Icode ->
                  if ind >= 4 then begin
                    off := !off + 4;
                    true
                  end
                  else if blank then begin
                    off := nn;
                    true
                  end
                  else false
              | Html_b kind -> not (blank && kind >= 6)
              | Para_b -> not blank
              | Doc | Setext _ | Heading_b _ | Hr _ | Footdef _ -> false
            in
            if matched && not !line_done then begin
              container := k;
              walk ()
            end
      in
      walk ();
      if not !line_done then begin
        let last_matched = !container in
        let old_tip = deepest doc in
        let all_closed = ref (last_matched == old_tip) in
        let close_unmatched () =
          if not !all_closed then begin
            (match last_open last_matched with Some k -> close_from k | None -> ());
            all_closed := true
          end
        in
        let add_child kind =
          let rec up c =
            if can_contain c.bk kind then c
            else begin
              finalize c;
              match c.bparent with Some p -> up p | None -> c
            end
          in
          let parent = up !container in
          let nd =
            {
              bk = kind;
              bline = lnum;
              kids = [];
              blines = [];
              defs = [];
              opened = true;
              bparent = Some parent;
            }
          in
          parent.kids <- nd :: parent.kids;
          container := nd;
          nd
        in
        let started = ref false in
        let consumed = ref false in
        let is_para nd = match nd.bk with Para_b -> true | _ -> false in
        let tip_is_para () = (not !started) && is_para old_tip in
        let go = ref (match !container.bk with Fence _ | Icode | Html_b _ -> false | _ -> true) in
        while !go do
          go := false;
          let nn = nonspace () in
          let ind = nn - !off in
          let indented = ind >= 4 && not book in
          let blank = blank_from s nn in
          if blank then ()
          else if (not indented) && s.[nn] = '>' then begin
            off := nn + 1;
            if !off < n && s.[!off] = ' ' then incr off;
            close_unmatched ();
            ignore (add_child Quote);
            started := true;
            go := true
          end
          else
            match if book then footdef s nn else None with
            | Some (id, text) ->
                close_unmatched ();
                finalize (add_child (Footdef (id, text)));
                consumed := true
            | None -> (
                let heading = if indented then None else atx s nn in
                match heading with
                | Some (lv, content) ->
                    close_unmatched ();
                    finalize (add_child (Heading_b (lv, content)));
                    consumed := true
                | None -> (
                    match if indented then None else fence_open s nn with
                    | Some (fch, flen) ->
                        close_unmatched ();
                        ignore (add_child (Fence { fch; flen; findent = ind }));
                        consumed := true
                    | None -> (
                        let seven =
                          (not (is_para !container))
                          && not ((not !all_closed) && is_para old_tip && not !started)
                        in
                        match if indented || book then None else html_start s nn ~seven with
                        | Some kind ->
                            close_unmatched ();
                            ignore (add_child (Html_b kind))
                        | None -> (
                            let setext =
                              if indented || book || not (is_para !container) then None
                              else
                                match setext_line s nn with
                                | Some lv ->
                                    let p = !container in
                                    close_unmatched ();
                                    finalize p;
                                    (* goldmark takes a table out of the paragraph first: a paragraph
                                   that was all table leaves the line to a thematic break. *)
                                    if fst (split_table (List.rev p.blines)) = [] then begin
                                      container := Option.get p.bparent;
                                      None
                                    end
                                    else begin
                                      p.bk <- Setext lv;
                                      container := Option.get p.bparent;
                                      Some ()
                                    end
                                | None -> None
                            in
                            match setext with
                            | Some () -> consumed := true
                            | None -> (
                                match if indented then None else thematic s nn with
                                | Some c ->
                                    close_unmatched ();
                                    finalize (add_child (Hr c));
                                    consumed := true
                                | None -> (
                                    let marker =
                                      if
                                        indented
                                        && not
                                             (match !container.bk with Lst _ -> true | _ -> false)
                                      then None
                                      else if indented then None
                                      else list_marker s nn ~interrupt:(is_para !container)
                                    in
                                    match marker with
                                    | Some (ordered, mark, _, mlen) ->
                                        let me = nn + mlen in
                                        let k = ref me in
                                        while !k < n && s.[!k] = ' ' && !k - me < 5 do
                                          incr k
                                        done;
                                        let sp = !k - me in
                                        let blank_item = blank_from s !k in
                                        let padding =
                                          if sp >= 5 || sp < 1 || blank_item then begin
                                            off := if me < n && s.[me] = ' ' then me + 1 else me;
                                            mlen + 1
                                          end
                                          else begin
                                            off := me + sp;
                                            mlen + sp
                                          end
                                        in
                                        close_unmatched ();
                                        (match !container.bk with
                                        | Lst l when l.ordered = ordered && l.mark = mark -> ()
                                        | _ -> ignore (add_child (Lst { ordered; mark })));
                                        ignore (add_child (Item { width = ind + padding }));
                                        started := true;
                                        go := true
                                    | None ->
                                        if indented && (not (tip_is_para ())) && not blank then begin
                                          off := !off + 4;
                                          close_unmatched ();
                                          ignore (add_child Icode)
                                        end))))))
        done;
        if not !consumed then begin
          let nn = nonspace () in
          let blank = blank_from s nn in
          if (not !all_closed) && (not blank) && is_para old_tip then
            old_tip.blines <- (String.sub s nn (n - nn), lnum) :: old_tip.blines
          else begin
            close_unmatched ();
            let c = !container in
            match c.bk with
            | Para_b -> c.blines <- (String.sub s nn (n - nn), lnum) :: c.blines
            | Fence _ | Icode -> c.blines <- (String.sub s !off (n - !off), lnum) :: c.blines
            | Html_b kind ->
                let rest = String.sub s !off (n - !off) in
                c.blines <- (rest, lnum) :: c.blines;
                if kind <= 5 && html_ends kind rest then finalize c
            | _ ->
                if not blank then begin
                  let p = add_child Para_b in
                  p.blines <- [ (String.sub s nn (n - nn), lnum) ]
                end
          end
        end
      end)
    src;
  close_from doc;
  doc

(* Paragraph lines as goldmark hands them to the inline parser: a line break between lines, a
   backslash before one dropped, trailing white space trimmed. *)
let join_lines ls =
  let b = Buffer.create 64 in
  let rec go = function
    | [] -> ()
    | [ (l, _) ] -> Buffer.add_string b (rtrim l)
    | (l, _) :: rest ->
        let n = String.length l in
        if n >= 1 && l.[n - 1] = '\\' && (n = 1 || l.[n - 2] <> '\\') then
          Buffer.add_substring b l 0 (n - 1)
        else Buffer.add_string b (rtrim l);
        Buffer.add_char b '\n';
        go rest
  in
  go ls;
  Buffer.contents b

let width_title t =
  let t = go_trim t in
  let n = String.length t in
  let j = ref 0 in
  while !j < n && ascii_digit t.[!j] do
    incr j
  done;
  if !j = 0 then Fit
  else begin
    if !j + 1 < n && t.[!j] = '.' && ascii_digit t.[!j + 1] then begin
      incr j;
      while !j < n && ascii_digit t.[!j] do
        incr j
      done
    end;
    let num = float_of_string (String.sub t 0 !j) in
    let k = ref !j in
    while !k < n && re_space t.[!k] do
      incr k
    done;
    let unit = String.sub t !k (n - !k) in
    if unit = "mm" then Mm num else if unit = "%" then Share (num /. 100.) else Fit
  end

type pctx = { cx : ictx; dirs : string list }

let inlines_of cx ?task text line = runs cx (parse_inlines ?task cx text) line

let table_block cx (line, align, head, rows) =
  let cell c = if c = "" then [] else inlines_of cx c line in
  (* In source order, so problems are too. *)
  let head = List.map cell head in
  let rows = List.map (List.map cell) rows in
  { kind = Table { align; head; rows }; line; center = false }

let para_blocks cx ls =
  let para = function
    | [] -> []
    | (_, line) :: _ as ls -> (
        let root = parse_inlines cx (join_lines ls) in
        match root.first with
        | Some ({ ik = Img (src, title); _ } as img) when img.next = None ->
            [
              {
                kind = Image { src; alt = node_text img; size = width_title title };
                line;
                center = false;
              };
            ]
        | _ -> [ { kind = Para (runs cx root line); line; center = false } ])
  in
  match split_table ls with
  | pre, None -> para pre
  | pre, Some t ->
      let before = para pre in
      before @ [ table_block cx t ]

let rec convert cx (kids : bn list) =
  List.concat_map
    (fun k ->
      match k.bk with
      | Heading_b (lv, raw) ->
          if lv > 3 then
            cx.add k.bline
              (Printf.sprintf "Heading level %d is too deep." lv)
              "Use at most three heading levels: #, ## and ###.";
          [
            { kind = Heading (min lv 3, inlines_of cx raw k.bline); line = k.bline; center = false };
          ]
      | Setext lv -> (
          List.iter
            (fun line ->
              cx.add line "LinkReferenceDefinition is not supported."
                "Use paragraphs, headings, lists, tables, images, quotes (boxes) and ::: \
                 directives.")
            (List.rev k.defs);
          match split_table (List.rev k.blines) with
          | [], _ -> []
          | ((_, line) :: _ as pre), table ->
              let heading =
                { kind = Heading (lv, inlines_of cx (join_lines pre) line); line; center = false }
              in
              heading :: (match table with Some t -> [ table_block cx t ] | None -> []))
      | Para_b ->
          (* goldmark makes a node of each definition, which Go lfm did not know. *)
          List.iter
            (fun line ->
              cx.add line "LinkReferenceDefinition is not supported."
                "Use paragraphs, headings, lists, tables, images, quotes (boxes) and ::: \
                 directives.")
            (List.rev k.defs);
          para_blocks cx (List.rev k.blines)
      | Hr c ->
          [ { kind = (if c = '-' then Page_break else Ornament); line = k.bline; center = false } ]
      | Lst { ordered; _ } ->
          let items = ref [] in
          list_items cx k 0 k.bline items;
          [ { kind = List { ordered; items = List.rev !items }; line = k.bline; center = false } ]
      | Quote -> [ { kind = Box (convert cx (List.rev k.kids)); line = k.bline; center = false } ]
      | Fence _ | Icode ->
          let line = match List.rev k.blines with (_, l) :: _ -> l | [] -> k.bline in
          cx.add line "Code blocks have no place in an editable file."
            "Write the text as paragraphs; a table lays out structured text.";
          []
      | Html_b _ ->
          cx.add k.bline "Raw HTML does not reach Office, Google or Apple apps."
            "Use Markdown, a table or a ::: directive.";
          []
      | Doc | Item _ | Footdef _ -> [])
    kids

(* A list's items, nested lists flattened after their item with a deeper level. *)
and list_items cx lst level line acc =
  (* Nothing in a list is dropped silently: what an item cannot hold is a problem at its line. *)
  let not_text at =
    cx.add at "A list item holds text and lists only."
      "Put the table, heading, quote or picture after the list."
  in
  if level > 2 then
    cx.add line "Lists nest at most three levels."
      "Flatten the list or make a heading of the outer level."
  else
    List.iter
      (fun it ->
        let check = ref false and checked = ref false and ins = ref [] and nested = ref [] in
        List.iteri
          (fun idx c ->
            match c.bk with
            | Lst _ -> nested := c :: !nested
            | Para_b -> (
                let pre, table = split_table (List.rev c.blines) in
                (match pre with
                | [] -> ()
                | (_, first) :: _ -> (
                    let root = parse_inlines ~task:(idx = 0) cx (join_lines pre) in
                    match root.first with
                    | Some ({ ik = Img _; _ } as img) when img.next = None -> not_text first
                    | first_node ->
                        (match first_node with
                        | Some { ik = Check b; _ } ->
                            check := true;
                            checked := b
                        | _ -> ());
                        let r = runs cx root line in
                        if !ins <> [] then ins := !ins @ [ line_break ];
                        ins := !ins @ r));
                match table with Some (tline, _, _, _) -> not_text tline | None -> ())
            | Heading_b _ | Setext _ | Hr _ | Quote | Footdef _ -> not_text c.bline
            (* Code and HTML keep their own, more precise problems. *)
            | Fence _ | Icode | Html_b _ -> ignore (convert cx [ c ])
            | Doc | Item _ -> ())
          (List.rev it.kids);
        acc := { level; check = !check; checked = !checked; inlines = !ins } :: !acc;
        List.iter (fun l -> list_items cx l (level + 1) line acc) (List.rev !nested))
      (List.rev lst.kids)

let markdown_blocks cx (ls : string array) first =
  let refs = Hashtbl.create 4 in
  let doc = parse_chunk ls first refs in
  convert { cx with refs; open_quotes = [| 0; 0 |] } (List.rev doc.kids)

(* One line of a directive as inline Markdown: a paragraph's runs, else the line as it is. *)
let inline_text cx s line =
  if s = "" then []
  else
    match markdown_blocks cx [| s |] line with [ { kind = Para ins; _ } ] -> ins | _ -> [ run s ]

(* ── Directives ── *)

let directive t =
  let n = String.length t in
  if n < 4 || not (String.starts_with ~prefix:":::" t) then None
  else
    let i = skip_ws t 3 in
    let j = ref i in
    while !j < n && t.[!j] >= 'a' && t.[!j] <= 'z' do
      incr j
    done;
    if !j = i then None
    else
      let k = skip_ws t !j in
      Some (String.sub t i (!j - i), String.sub t k (n - k))

(* Go's strings.Fields. *)
let go_fields s =
  let n = String.length s in
  let out = ref [] in
  let rec go i start =
    if i >= n then (if start < n then out := String.sub s start (n - start) :: !out)
    else
      let c, l = Utf8.decode s i in
      if space_cp c then begin
        if start < i then out := String.sub s start (i - start) :: !out;
        go (i + l) (i + l)
      end
      else go (i + l) start
  in
  go 0 0;
  List.rev !out

(* A column share: a positive decimal number. *)
let share w =
  let n = String.length w in
  let i = ref (if n > 0 && (w.[0] = '+' || w.[0] = '-') then 1 else 0) in
  let digits = ref 0 in
  let scan () =
    while !i < n && ascii_digit w.[!i] do
      incr i;
      incr digits
    done
  in
  scan ();
  if !i < n && w.[!i] = '.' then begin
    incr i;
    scan ()
  end;
  let ok_exp =
    if !i < n && (w.[!i] = 'e' || w.[!i] = 'E') then begin
      incr i;
      if !i < n && (w.[!i] = '+' || w.[!i] = '-') then incr i;
      let d = !i in
      while !i < n && ascii_digit w.[!i] do
        incr i
      done;
      !i > d
    end
    else true
  in
  if !digits = 0 || (not ok_exp) || !i <> n then None
  else
    match float_of_string_opt w with Some v when v > 0. && Float.is_finite v -> Some v | _ -> None

(* [notes], on a deck, takes each top-level [::: notes] block's line and blocks. *)
let parse_with ?notes ?(first_line = 1) ~lang ~directives (src : string array) =
  let problems = ref [] in
  let add line message hint = problems := ({ line; message; hint } : problem) :: !problems in
  let cx =
    { q = quotes lang; refs = Hashtbl.create 1; add; open_quotes = [| 0; 0 |]; book = false }
  in
  let p = { cx; dirs = directives } in
  let n = Array.length src in
  let trimmed = Array.map go_trim src in
  let dirs = Array.map directive trimmed in
  let close = Array.make n (-1) in
  let stack = ref [] in
  for k = 0 to n - 1 do
    match dirs.(k) with
    | Some _ -> stack := k :: !stack
    | None -> (
        if trimmed.(k) = ":::" then
          match !stack with
          | o :: rest ->
              close.(o) <- k;
              stack := rest
          | [] -> ())
  done;
  let line_of k = first_line + k in
  let rec blocks ~top a b =
    let out = ref [] in
    let emit bl = out := List.rev_append bl !out in
    let flush f t =
      if f < t then emit (markdown_blocks p.cx (Array.sub src f (t - f)) (line_of f))
    in
    let from = ref a and i = ref a in
    while !i < b do
      match dirs.(!i) with
      | None -> incr i
      | Some (name, rest) ->
          flush !from !i;
          let line = line_of !i in
          let e =
            if close.(!i) >= 0 && close.(!i) < b then close.(!i)
            else begin
              add line
                (Printf.sprintf "::: %s has no closing :::." name)
                "Close every directive with a line of three colons.";
              b
            end
          in
          let ia = !i + 1 and ib = e in
          (if not (List.mem name p.dirs) then
             add line
               (Printf.sprintf "Directive ::: %s is unknown here." name)
               ("Use " ^ String.concat ", " (List.map (fun d -> "::: " ^ d) p.dirs) ^ ".")
           else
             match name with
             | "title" -> (
                 let k = ref 0 in
                 try
                   for j = ia to ib - 1 do
                     let t = trimmed.(j) in
                     if t <> "" then begin
                       if !k >= 2 then begin
                         add (line_of j)
                           "A title holds one line of title and one optional line of subtitle."
                           "Put further text after the ::: title block.";
                         raise Exit
                       end;
                       let ins = inline_text p.cx t (line_of j) in
                       emit
                         [
                           {
                             kind = (if !k = 0 then Title ins else Subtitle ins);
                             line = line_of j;
                             center = false;
                           };
                         ];
                       incr k
                     end
                   done
                 with Exit -> ())
             | "center" ->
                 emit (List.map (fun bl -> { bl with center = true }) (blocks ~top:false ia ib))
             | "columns" ->
                 let widths =
                   List.filter_map
                     (fun w ->
                       match share w with
                       | Some v -> Some v
                       | None ->
                           add line
                             (Printf.sprintf "Column share %s is not a number." (go_quote w))
                             "Give the columns' widths as shares: ::: columns 1 2 makes the second \
                              twice as wide.";
                           None)
                     (go_fields rest)
                 in
                 let cols = ref [] and start = ref ia in
                 for j = ia to ib - 1 do
                   if trimmed.(j) = "+++" then begin
                     cols := blocks ~top:false !start j :: !cols;
                     start := j + 1
                   end
                 done;
                 cols := blocks ~top:false !start ib :: !cols;
                 let cols = List.rev !cols in
                 let count = List.length cols in
                 if count < 2 || count > 3 then
                   add line
                     (Printf.sprintf "Columns hold %d columns." count)
                     "Separate two or three columns with a line +++.";
                 let widths =
                   if widths = [] then List.map (fun _ -> 1.) cols
                   else if List.length widths <> count then begin
                     add line
                       (Printf.sprintf "Columns name %d widths for %d columns." (List.length widths)
                          count)
                       "Give one share per column, or none for equal columns.";
                     List.map (fun _ -> 1.) cols
                   end
                   else widths
                 in
                 emit [ { kind = Columns { cols; widths }; line; center = false } ]
             | "form" | "signature" ->
                 let signature = name = "signature" in
                 let fs = ref [] in
                 for j = ia to ib - 1 do
                   let l = src.(j) in
                   if trimmed.(j) <> "" then begin
                     let label, value =
                       match String.index_opt l ':' with
                       | Some k when not signature ->
                           (String.sub l 0 k, String.sub l (k + 1) (String.length l - k - 1))
                       | _ -> (l, "")
                     in
                     let label = inline_text p.cx (go_trim label) (line_of j) in
                     let value = inline_text p.cx (go_trim value) (line_of j) in
                     fs := { label; value } :: !fs
                   end
                 done;
                 let fs = List.rev !fs in
                 if fs = [] then
                   add line
                     ("::: " ^ name ^ " has no lines.")
                     "Write one field per line: Label: sample value.";
                 if signature && List.length fs > 3 then
                   add line "A signature row holds at most three lines."
                     "Start another ::: signature for more signers.";
                 emit
                   [
                     { kind = (if signature then Signature fs else Form fs); line; center = false };
                   ]
             | "notes" when Option.is_some notes ->
                 let inner = blocks ~top:false ia ib in
                 if top then Option.get notes line inner
                 else
                   add line "::: notes sits inside another ::: block."
                     "Write ::: notes at the top level of its slide, after the slide's content."
             | _ ->
                 add line
                   (Printf.sprintf "Directive ::: %s is unknown." name)
                   "Use one of the directives the deliverable's skill lists.");
          i := e + 1;
          from := e + 1
    done;
    flush !from b;
    List.rev !out
  in
  let bl = blocks ~top:true 0 n in
  (bl, List.rev !problems)

let parse ?first_line ~lang ~directives src = parse_with ?first_line ~lang ~directives src

let read ~lang ~directives src =
  let ls = lines src in
  let settings, start, p1 = front_matter ls in
  let body = Array.sub ls start (Array.length ls - start) in
  let blocks, p2 = parse ~first_line:(start + 1) ~lang ~directives body in
  (settings, blocks, p1 @ p2)

(* ── The slides dialect ── *)

type slide = { line : int; body : block list; notes : block list }

let slide_directives = [ "title"; "columns"; "notes" ]

let rule_hint =
  "Start a new slide with a line of exactly ---; a slide holds no page breaks or ornaments."

(* Leading spaces, a tab counting as four: a block construct starts at most three in. *)
let indent_of s =
  let n = String.length s in
  let rec go i w =
    if i >= n then (i, w)
    else match s.[i] with ' ' -> go (i + 1) (w + 1) | '\t' -> go (i + 1) (w + 4) | _ -> (i, w)
  in
  go 0 0

let slides ?(first_line = 1) ~lang (src : string array) =
  let n = Array.length src in
  let src = Array.copy src in
  let problems = ref [] in
  let add line message hint = problems := ({ line; message; hint } : problem) :: !problems in
  (* Cut before block parsing, so text above a --- is no heading: a line --- outside ::: blocks
     and code fences starts a slide. Any other rule is reported and read as a blank line, never as
     a slide break, a page break, an ornament or a heading's underline. *)
  let cuts = ref [] and open_dirs = ref [] and fence = ref None in
  for k = 0 to n - 1 do
    let s = src.(k) in
    let t = go_trim s in
    let i, w = indent_of s in
    match !fence with
    | Some (c, len) -> if w <= 3 && closing_fence s i c len then fence := None
    | None -> (
        match directive t with
        | Some (name, _) -> open_dirs := name :: !open_dirs
        | None -> (
            if t = ":::" && !open_dirs <> [] then open_dirs := List.tl !open_dirs
            else
              match if w <= 3 then fence_open s i else None with
              | Some f -> fence := Some f
              | None ->
                  if t = "---" && !open_dirs = [] then cuts := k :: !cuts
                  else if w <= 3 && thematic s i <> None then begin
                    (match !open_dirs with
                    | name :: _ when t = "---" ->
                        add (first_line + k)
                          (Printf.sprintf "--- inside ::: %s starts no slide." name)
                          "Close the ::: block with a line of three colons before the ---."
                    | _ ->
                        add (first_line + k)
                          (Printf.sprintf "%s does not start a slide." (go_quote t))
                          rule_hint);
                    src.(k) <- ""
                  end))
  done;
  (* A rule the cut cannot see, inside a quote, is reported where it stands. *)
  let rec sweep (bs : block list) =
    List.filter_map
      (fun (b : block) ->
        match b.kind with
        | Page_break | Ornament ->
            let k = b.line - first_line in
            let t = if k >= 0 && k < n then go_trim src.(k) else "---" in
            add b.line (Printf.sprintf "%s does not start a slide." (go_quote t)) rule_hint;
            None
        | Box ch -> Some { b with kind = Box (sweep ch) }
        | Columns c -> Some { b with kind = Columns { c with cols = List.map sweep c.cols } }
        | _ -> Some b)
      bs
  in
  let chunk a b =
    let notes = ref [] and notes_line = ref None in
    let on_notes line bs =
      if !notes_line = None then notes_line := Some line;
      notes := List.rev_append bs !notes
    in
    let body, found =
      parse_with ~notes:on_notes ~first_line:(first_line + a) ~lang ~directives:slide_directives
        (Array.sub src a (b - a))
    in
    problems := List.rev_append found !problems;
    let body = sweep body and notes = sweep (List.rev !notes) in
    let line =
      match body with
      | x :: _ -> x.line
      | [] -> (
          match !notes_line with
          | Some l -> l
          | None -> if a = 0 then first_line else first_line + a - 1)
    in
    { line; body; notes }
  in
  let rec go a = function [] -> [ chunk a n ] | k :: rest -> chunk a k :: go (k + 1) rest in
  let out = go 0 (List.rev !cuts) in
  (out, List.stable_sort (fun (x : problem) y -> compare x.line y.line) (List.rev !problems))

let read_slides ~lang src =
  let ls = lines src in
  let settings, start, p1 = front_matter ls in
  let body = Array.sub ls start (Array.length ls - start) in
  let out, p2 = slides ~first_line:(start + 1) ~lang body in
  (settings, out, p1 @ p2)

(* ── Tables ── *)

let space_len s j =
  let n = String.length s in
  if j >= n then 0
  else if re_space s.[j] then 1
  else if Text.at s j "\u{A0}" then 2
  else if Text.at s j "\u{202F}" then 3
  else 0

let currency_len s j =
  let n = String.length s in
  if j >= n then 0
  else if s.[j] = '$' then 1
  else if Text.at s j "\u{20AC}" then 3
  else if Text.at s j "\u{A3}" || Text.at s j "\u{A5}" then 2
  else 0

(* Go's number pattern, ^[\s(+\-−]*[$€£¥]?\s*[\d.,' ]*\d[\d.,' ]*\s*(%|[$€£¥]|[A-Za-z]{1,3})?[)]?$,
   with no-break and narrow no-break spaces as spaces: ties put them between a number and its
   unit. *)
let number_text s =
  let n = String.length s in
  let i = ref 0 in
  let rec lead () =
    let w = space_len s !i in
    if w > 0 then (
      i := !i + w;
      lead ())
    else if !i < n && (s.[!i] = '(' || s.[!i] = '+' || s.[!i] = '-') then (
      incr i;
      lead ())
    else if Text.at s !i "\u{2212}" then (
      i := !i + 3;
      lead ())
  in
  let spaces () =
    let rec go () =
      let w = space_len s !i in
      if w > 0 then (
        i := !i + w;
        go ())
    in
    go ()
  in
  lead ();
  i := !i + currency_len s !i;
  spaces ();
  let digits = ref false in
  let rec body () =
    if !i < n && ascii_digit s.[!i] then (
      digits := true;
      incr i;
      body ())
    else if !i < n && (s.[!i] = '.' || s.[!i] = ',' || s.[!i] = '\'' || s.[!i] = ' ') then (
      incr i;
      body ())
    else
      let w = space_len s !i in
      if w > 1 then (
        i := !i + w;
        body ())
  in
  body ();
  !digits
  &&
  (spaces ();
   (if !i < n && s.[!i] = '%' then incr i
    else
      let c = currency_len s !i in
      if c > 0 then i := !i + c
      else
        let j = ref !i in
        while !j < n && ascii_alpha s.[!j] do
          incr j
        done;
        if !j - !i <= 3 then i := !j);
   if !i < n && s.[!i] = ')' then incr i;
   !i = n)

let numeric_rows rows col =
  let rec go seen = function
    | [] -> seen
    | row :: rest ->
        if col >= Array.length row then go seen rest
        else
          let s = go_trim (plain row.(col)) in
          if s = "" then go seen rest else if number_text s then go true rest else false
  in
  go false rows

let numeric t col = col >= 0 && numeric_rows (List.map Array.of_list t.rows) col

let aligns t =
  let rows = lazy (List.map Array.of_list t.rows) in
  List.mapi
    (fun i a ->
      match a with Some a -> a | None -> if numeric_rows (Lazy.force rows) i then Right else Left)
    t.align

let widths t =
  let n = List.length t.align in
  let w = Array.make n 0. in
  let measure row =
    List.iteri
      (fun i c ->
        if i < n then w.(i) <- Float.max w.(i) (Float.min (float (Utf8.length (plain c))) 36.))
      row
  in
  measure t.head;
  List.iter measure t.rows;
  let w = Array.map (fun x -> Float.max x 6. +. 3.) w in
  let total = Array.fold_left ( +. ) 0. w in
  Array.to_list (Array.map (fun x -> x /. total) w)

(* ── HTML ── *)

let escape_html s =
  let b = Buffer.create (String.length s + 8) in
  String.iter
    (function
      | '<' -> Buffer.add_string b "&lt;"
      | '>' -> Buffer.add_string b "&gt;"
      | '&' -> Buffer.add_string b "&amp;"
      | '\'' -> Buffer.add_string b "&#39;"
      | '"' -> Buffer.add_string b "&#34;"
      | c -> Buffer.add_char b c)
    s;
  Buffer.contents b

let html b rs =
  List.iter
    (fun x ->
      if x.break then Buffer.add_string b "<br>";
      let t = escape_html x.text in
      let t = if x.bold then "<strong>" ^ t ^ "</strong>" else t in
      let t = if x.italic then "<em>" ^ t ^ "</em>" else t in
      let t = if x.fill then {|<span class="fill">|} ^ t ^ "</span>" else t in
      let t =
        match x.link with
        | Some l -> {|<a href="|} ^ escape_html l ^ {|">|} ^ t ^ "</a>"
        | None -> t
      in
      Buffer.add_string b t)
    rs

(* ── The book profile ── *)

module Book = struct
  type t = {
    title : string;
    body : string;
    images : string list;
    links : string list;
    ids : string list;
  }

  let escape s =
    let b = Buffer.create (String.length s + 8) in
    String.iter
      (function
        | '&' -> Buffer.add_string b "&amp;"
        | '<' -> Buffer.add_string b "&lt;"
        | '>' -> Buffer.add_string b "&gt;"
        | '"' -> Buffer.add_string b "&quot;"
        | c -> Buffer.add_char b c)
      s;
    Buffer.contents b

  (* Go lfm's book quotation marks: double open and close, single open and close; by the whole
     tag, else its base, else English. *)
  let marks =
    [
      ("de", ("\u{201E}", "\u{201C}", "\u{201A}", "\u{2018}"));
      ("de-ch", ("\u{AB}", "\u{BB}", "\u{2039}", "\u{203A}"));
      ("fr", ("\u{AB}\u{A0}", "\u{A0}\u{BB}", "\u{2039}\u{A0}", "\u{A0}\u{203A}"));
      ("es", ("\u{AB}", "\u{BB}", "\u{201C}", "\u{201D}"));
      ("it", ("\u{AB}", "\u{BB}", "\u{201C}", "\u{201D}"));
      ("pl", ("\u{201E}", "\u{201D}", "\u{201A}", "\u{2019}"));
      ("cs", ("\u{201E}", "\u{201C}", "\u{201A}", "\u{2018}"));
      ("sv", ("\u{201D}", "\u{201D}", "\u{2019}", "\u{2019}"));
      ("da", ("\u{BB}", "\u{AB}", "\u{203A}", "\u{2039}"));
    ]

  let quotes lang =
    let lang = String.lowercase_ascii lang in
    let base =
      match String.index_opt lang '-' with Some i -> String.sub lang 0 i | None -> lang
    in
    let q = quotes "en" in
    match
      match List.assoc_opt lang marks with Some _ as m -> m | None -> List.assoc_opt base marks
    with
    | Some (ldq, rdq, lsq, rsq) -> { q with ldq; rdq; lsq; rsq }
    | None -> q

  (* HTML comments as the newlines they span, so every line keeps its number; an unclosed one
     runs to the end. *)
  let uncommented source =
    if not (Text.contains source "<!--") then source
    else
      let n = String.length source in
      let b = Buffer.create n in
      let newlines i j =
        for k = i to j - 1 do
          if source.[k] = '\n' then Buffer.add_char b '\n'
        done
      in
      let rec go i =
        match Text.find ~from:i source "<!--" with
        | Some j -> (
            Buffer.add_substring b source i (j - i);
            match Text.find ~from:(j + 4) source "-->" with
            | Some k ->
                newlines j (k + 3);
                go (k + 3)
            | None -> newlines j n)
        | None -> Buffer.add_substring b source i (n - i)
      in
      go 0;
      Buffer.contents b

  (* A heading's text as the title: as written, without its emphasis marks. *)
  let title_text s =
    String.concat ""
      (List.filter_map
         (fun c -> if c = '*' || c = '_' || c = '`' then None else Some (String.make 1 c))
         (List.init (String.length s) (String.get s)))

  type acc = {
    b : Buffer.t;
    mutable images : string list;
    mutable links : string list;
    numbers : (string, int) Hashtbl.t;
    mutable notes : string list;  (** referred to, the latest first *)
  }

  (* Inline nodes as XHTML: a soft line break is a space, raw HTML is text, a footnote reference
     is numbered by first reference, whatever its label; the first carries the id its note links
     back to. *)
  let rec inlines acc nd =
    let b = acc.b in
    iter_children
      (fun c ->
        match c.ik with
        | Txt t | Typo t | Raw_html t -> Buffer.add_string b (escape t)
        | Brk -> Buffer.add_char b ' '
        | Code t -> Printf.bprintf b "<code>%s</code>" (escape t)
        | Emph lv ->
            let tag = if lv >= 2 then "strong" else "em" in
            Printf.bprintf b "<%s>" tag;
            inlines acc c;
            Printf.bprintf b "</%s>" tag
        | Lnk d ->
            acc.links <- d :: acc.links;
            Printf.bprintf b "<a href=\"%s\">" (escape d);
            inlines acc c;
            Buffer.add_string b "</a>"
        | Auto (u, l) ->
            acc.links <- u :: acc.links;
            Printf.bprintf b "<a href=\"%s\">%s</a>" (escape u) (escape l)
        | Img (src, _) ->
            acc.images <- src :: acc.images;
            Printf.bprintf b "<img src=\"%s\" alt=\"%s\"/>" (escape src) (escape (node_text c))
        | Fnref id ->
            let first = not (Hashtbl.mem acc.numbers id) in
            if first then begin
              Hashtbl.replace acc.numbers id (Hashtbl.length acc.numbers + 1);
              acc.notes <- id :: acc.notes
            end;
            Printf.bprintf b "<sup><a epub:type=\"noteref\" href=\"#fn-%s\"%s>%d</a></sup>"
              (escape id)
              (if first then Printf.sprintf " id=\"fnref-%s\"" (escape id) else "")
              (Hashtbl.find acc.numbers id)
        | Check _ | Root -> ())
      nd

  let render ~lang source =
    let refs = Hashtbl.create 4 in
    let doc = parse_chunk ~book:true (lines (uncommented source)) 1 refs in
    let cx =
      { q = quotes lang; refs; add = (fun _ _ _ -> ()); open_quotes = [| 0; 0 |]; book = true }
    in
    let acc =
      {
        b = Buffer.create (String.length source * 2);
        images = [];
        links = [];
        numbers = Hashtbl.create 8;
        notes = [];
      }
    in
    let b = acc.b in
    let title = ref "" and defs = ref [] in
    (* A paragraph's inside, and whether it is an image alone, a figure. *)
    let para k =
      let root = parse_inlines cx (join_lines (List.rev k.blines)) in
      let figure =
        match root.first with Some { ik = Img _; next = None; _ } -> true | _ -> false
      in
      (figure, root)
    in
    (* Blocks, each closed by a line break; [inner] leaves the last one off. *)
    let rec blocks ~inner kids =
      let start = Buffer.length b in
      List.iter block kids;
      let len = Buffer.length b in
      if inner && len > start && Buffer.nth b (len - 1) = '\n' then Buffer.truncate b (len - 1)
    and heading lv raw =
      if lv = 1 && !title = "" then title := title_text raw
      else begin
        let h = min 6 (lv + 1) in
        Printf.bprintf b "<h%d>" h;
        inlines acc (parse_inlines cx raw);
        Printf.bprintf b "</h%d>\n" h
      end
    and block k =
      match k.bk with
      | Heading_b (lv, raw) -> heading lv raw
      | Setext lv -> heading lv (join_lines (List.rev k.blines))
      | Para_b when k.blines = [] -> ()
      | Para_b ->
          let figure, root = para k in
          let tag = if figure then "figure" else "p" in
          Printf.bprintf b "<%s>" tag;
          inlines acc root;
          Printf.bprintf b "</%s>\n" tag
      | Hr _ -> Buffer.add_string b "<hr class=\"scene\"/>\n"
      | Footdef (id, text) -> defs := (id, text) :: !defs
      | Quote ->
          Buffer.add_string b "<blockquote>";
          blocks ~inner:true (List.rev k.kids);
          Buffer.add_string b "</blockquote>\n"
      | Lst { ordered; _ } ->
          let tag = if ordered then "ol" else "ul" in
          Printf.bprintf b "<%s>\n" tag;
          List.iter
            (fun it ->
              Buffer.add_string b "<li>";
              (* A paragraph alone, as a tight list holds it. *)
              (match List.rev it.kids with
              | [ ({ bk = Para_b; _ } as p) ] when p.blines <> [] -> (
                  match para p with
                  | false, root -> inlines acc root
                  | true, root ->
                      Buffer.add_string b "<figure>";
                      inlines acc root;
                      Buffer.add_string b "</figure>")
              | kids -> blocks ~inner:true kids);
              Buffer.add_string b "</li>\n")
            (List.rev k.kids);
          Printf.bprintf b "</%s>\n" tag
      | Fence _ | Icode ->
          Printf.bprintf b "<pre><code>%s</code></pre>\n"
            (escape (String.concat "\n" (List.rev_map fst k.blines)))
      | Html_b _ -> Printf.bprintf b "<p>%s</p>\n" (escape (join_lines (List.rev k.blines)))
      | Doc | Item _ -> blocks ~inner:false (List.rev k.kids)
    in
    blocks ~inner:false (List.rev doc.kids);
    (* The notes in the order they are first referred to, each led by its number, linked back;
       notes never referred to after them, in their order. *)
    let rank (id, _) = match Hashtbl.find_opt acc.numbers id with Some r -> r | None -> max_int in
    let ids = ref [] in
    (match List.stable_sort (fun x y -> compare (rank x) (rank y)) (List.rev !defs) with
    | [] -> ()
    | ns ->
        Buffer.add_string b "<section epub:type=\"footnotes\" class=\"footnotes\">\n";
        List.iter
          (fun (id, t) ->
            ids := ("fn-" ^ id) :: !ids;
            Printf.bprintf b "<aside epub:type=\"footnote\" id=\"fn-%s\"><p>" (escape id);
            (match Hashtbl.find_opt acc.numbers id with
            | Some r -> Printf.bprintf b "<a href=\"#fnref-%s\">%d</a>. " (escape id) r
            | None -> ());
            inlines acc (parse_inlines cx t);
            Buffer.add_string b "</p></aside>\n")
          ns;
        Buffer.add_string b "</section>\n");
    {
      title = !title;
      body = Buffer.contents b;
      images = List.rev acc.images;
      links = List.rev acc.links;
      ids = List.map (fun n -> "fnref-" ^ n) acc.notes @ !ids;
    }
end

(* ── The paper profile ── *)

module Paper = struct
  type ref_kind = Fig | Tbl | Eq | Sec
  type cite = { key : string; prefix : string; locator : string; suppress : bool }

  type inline =
    | Text of string
    | Emph of inline list
    | Strong of inline list
    | Code of string
    | Link of { target : string; text : inline list }
    | Math of { tex : string; display : bool; line : int }
    | Cite of { items : cite list; narrative : bool; line : int }
    | Ref of { refs : (ref_kind * string) list; line : int }
    | Note of { label : string; line : int }

  type attr = { id : string option; unnumbered : bool; pairs : (string * string) list }
  type ptable = { align : align option list; head : inline list list; rows : inline list list list }

  type kind =
    | Heading of { level : int; text : inline list; id : string option; numbered : bool }
    | Para of inline list
    | Equation of { tex : string; id : string option }
    | Figure of {
        src : string;
        caption : inline list;
        id : string option;
        pairs : (string * string) list;
      }
    | Chart of { spec : string; spec_line : int; caption : inline list; id : string option }
    | Table of { table : ptable; caption : inline list; id : string option }
    | Listing of { info : string; text : string }
    | List of { ordered : bool; items : block list list }
    | Quote of block list
    | Footnote of { label : string; text : inline list }

  and block = { kind : kind; line : int }

  type value = Scalar of string | Items of item list
  and item = Plain of string * int | Fields of field list * int
  and field = { key : string; value : value; line : int }

  type t = { front : field list; blocks : block list; problems : problem list }

  let ref_kind label =
    let pre p = String.starts_with ~prefix:p label && String.length label > String.length p in
    if pre "fig:" then Some Fig
    else if pre "tbl:" then Some Tbl
    else if pre "eq:" then Some Eq
    else if pre "sec:" then Some Sec
    else None

  (* ── Front matter: key: value, block scalars, flow and block lists, lists of maps ── *)

  let indent s =
    let n = String.length s in
    let i = ref 0 in
    while !i < n && s.[!i] = ' ' do
      incr i
    done;
    !i

  let unquote v =
    let v = String.trim v in
    let n = String.length v in
    if n >= 2 && ((v.[0] = '"' && v.[n - 1] = '"') || (v.[0] = '\'' && v.[n - 1] = '\'')) then
      String.sub v 1 (n - 2)
    else v

  (* [key: value] as a key of letters, digits, hyphens and underscores, lowercased. *)
  let key_value s =
    let s = String.trim s in
    let n = String.length s in
    let k = ref 0 in
    while
      !k < n
      && match s.[!k] with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' -> true | _ -> false
    do
      incr k
    done;
    if !k > 0 && !k < n && s.[!k] = ':' && (!k + 1 = n || s.[!k + 1] = ' ') then
      Some
        ( String.lowercase_ascii (String.sub s 0 !k),
          String.trim (String.sub s (!k + 1) (n - !k - 1)) )
    else None

  let flow v =
    let n = String.length v in
    if n >= 2 && v.[0] = '[' && v.[n - 1] = ']' then
      Some
        (String.split_on_char ',' (String.sub v 1 (n - 2))
        |> List.map unquote
        |> List.filter (( <> ) ""))
    else None

  let front_matter (ls : string array) =
    let n = Array.length ls in
    let problems = ref [] in
    let add line message hint = problems := ({ line; message; hint } : problem) :: !problems in
    if n = 0 || go_trim ls.(0) <> "---" then ([], 0, [])
    else
      let rec close i =
        if i >= n then -1
        else
          let t = go_trim ls.(i) in
          if t = "---" || t = "..." then i else close (i + 1)
      in
      let e = close 1 in
      let stop = if e < 0 then n else e in
      if e < 0 then
        add 1 "The front matter has no closing ---."
          "End the front matter with a line of three hyphens.";
      let skip i =
        i < stop && (go_trim ls.(i) = "" || String.starts_with ~prefix:"#" (go_trim ls.(i)))
      in
      let rec next i = if skip i then next (i + 1) else i in
      (* A block scalar after [key: |] or [key: >]: the lines indented deeper than [base]. *)
      let block_scalar i base folded =
        let rec go j acc =
          if j < stop && (go_trim ls.(j) = "" || indent ls.(j) > base) then
            go (j + 1) (String.trim ls.(j) :: acc)
          else (j, List.rev acc)
        in
        let j, parts = go i [] in
        let rec trim_end = function "" :: r -> trim_end r | l -> l in
        let parts = List.rev (trim_end (List.rev parts)) in
        let text =
          if folded then
            String.concat ""
              (List.mapi
                 (fun k p ->
                   if p = "" then "\n\n"
                   else if k = 0 || List.nth parts (k - 1) = "" then p
                   else " " ^ p)
                 parts)
          else String.concat "\n" parts
        in
        (j, text)
      in
      (* The fields of one map whose keys sit at indentation [ind], from line [i]. *)
      let rec fields i ind =
        let i = next i in
        if i >= stop then (i, [])
        else
          let l = ls.(i) in
          let d = indent l in
          if d <> ind || String.starts_with ~prefix:"- " (String.trim l) then (i, [])
          else
            match key_value l with
            | None ->
                add (i + 1)
                  (Printf.sprintf "Front matter line %s is not key: value."
                     (go_quote (String.trim l)))
                  "Write each setting as key: value; list items start with \"- \".";
                fields (i + 1) ind
            | Some (key, v) ->
                let j, value = value (i + 1) d v in
                let k, rest = fields j ind in
                (k, { key; value; line = i + 1 } :: rest)
      and value i d v =
        match v with
        | "|" | "|-" | ">" | ">-" ->
            let j, text = block_scalar i d (v.[0] = '>') in
            (j, Scalar text)
        | "" ->
            let j = next i in
            if
              j < stop
              && indent ls.(j) >= d
              && String.starts_with ~prefix:"- " (String.trim ls.(j) ^ " ")
            then
              let ind = indent ls.(j) in
              let k, its = items j ind in
              (k, Items its)
            else (i, Scalar "")
        | v -> (
            match flow v with
            | Some l -> (i, Items (List.map (fun s -> Plain (s, i)) l))
            | None -> (i, Scalar (unquote v)))
      and items i ind =
        let i = next i in
        if i >= stop || indent ls.(i) <> ind then (i, [])
        else
          let t = String.trim ls.(i) in
          if not (t = "-" || String.starts_with ~prefix:"- " t) then (i, [])
          else
            let rest = String.trim (String.sub t 1 (String.length t - 1)) in
            let line = i + 1 in
            let j, it =
              match key_value rest with
              | Some _ ->
                  (* The map's first key follows the dash; the others align with it. *)
                  let after_dash =
                    let l = ls.(i) in
                    let k = ref (ind + 1) in
                    while !k < String.length l && l.[!k] = ' ' do
                      incr k
                    done;
                    !k
                  in
                  let key, v = Option.get (key_value rest) in
                  let j, value = value (i + 1) after_dash v in
                  let k, more = fields j after_dash in
                  (k, Fields ({ key; value; line } :: more, line))
              | None -> (i + 1, Plain (unquote rest, line))
            in
            let k, more = items j ind in
            (k, it :: more)
      in
      let rec top i acc =
        let i = next i in
        if i >= stop then List.rev acc
        else
          let l = ls.(i) in
          if indent l > 0 then begin
            add (i + 1)
              (Printf.sprintf "Front matter line %s is indented under no key."
                 (go_quote (String.trim l)))
              "Indent only the lines that belong to the key above: list items and their fields.";
            top (i + 1) acc
          end
          else
            match key_value l with
            | None ->
                add (i + 1)
                  (Printf.sprintf "Front matter line %s is not key: value." (go_quote l))
                  "Write each setting as key: value; list items start with \"- \".";
                top (i + 1) acc
            | Some (key, v) ->
                let j, value = value (i + 1) 0 v in
                let acc = List.filter (fun (f : field) -> f.key <> key) acc in
                top (max j (i + 1)) ({ key; value; line = i + 1 } :: acc)
      in
      let fs = top 1 [] in
      (fs, (if e < 0 then n else e + 1), List.rev !problems)

  let field key fs = List.find_opt (fun (f : field) -> f.key = key) fs
  let text = function Scalar s -> s | Items _ -> ""

  (* ── Attributes: {#id}, {-}, {.unnumbered}, {key=value} ── *)

  let attr_of s =
    let toks = List.filter (( <> ) "") (String.split_on_char ' ' s) in
    let ok = ref true in
    let a =
      List.fold_left
        (fun a t ->
          if t = "-" || t = ".unnumbered" then { a with unnumbered = true }
          else if String.length t > 1 && t.[0] = '#' then
            { a with id = Some (String.sub t 1 (String.length t - 1)) }
          else if String.length t > 1 && t.[0] = '.' then a
          else
            match String.index_opt t '=' with
            | Some k when k > 0 ->
                {
                  a with
                  pairs =
                    a.pairs
                    @ [
                        (String.sub t 0 k, unquote (String.sub t (k + 1) (String.length t - k - 1)));
                      ];
                }
            | _ ->
                ok := false;
                a)
        { id = None; unnumbered = false; pairs = [] }
        toks
    in
    if !ok && toks <> [] then Some a else None

  (* A trailing attribute block: the text before it and the attributes. *)
  let trailing_attr s =
    let t = rtrim s in
    let n = String.length t in
    if n >= 3 && t.[n - 1] = '}' then
      match String.rindex_opt t '{' with
      | Some k when not (String.contains (String.sub t k (n - k)) '\n') -> (
          match attr_of (String.sub t (k + 1) (n - k - 2)) with
          | Some a -> Some (rtrim (String.sub t 0 k), a)
          | None -> None)
      | _ -> None
    else None

  (* ── Inline: citations, cross-references, math and notes ahead of the Markdown ── *)

  let sentinel = "\u{FDD0}"
  let key_char c = ascii_alnum c || c = '_'

  (* A citation key from [k]: letters, digits and underscores, with single : . / - + inside. *)
  let key_end s k =
    let n = String.length s in
    if k >= n || not (key_char s.[k]) then k
    else
      let j = ref (k + 1) in
      let continue = ref true in
      while !continue do
        if !j < n && key_char s.[!j] then incr j
        else if
          !j + 1 < n
          && (match s.[!j] with ':' | '.' | '/' | '-' | '+' -> true | _ -> false)
          && key_char s.[!j + 1]
        then j := !j + 2
        else continue := false
      done;
      !j

  (* One part of a bracketed group: [prefix @key, locator] or [-@key]. *)
  let cite_part part =
    let part = String.trim part in
    let n = String.length part in
    let rec at i =
      match String.index_from_opt part i '@' with
      | None -> None
      | Some p ->
          if p = 0 || not (key_char part.[p - 1] || part.[p - 1] = '@') then Some p else at (p + 1)
    in
    if n = 0 then None
    else
      match at 0 with
      | None -> None
      | Some p ->
          let e = key_end part (p + 1) in
          if e = p + 1 then None
          else
            let suppress = p > 0 && part.[p - 1] = '-' in
            let prefix = String.trim (String.sub part 0 (if suppress then p - 1 else p)) in
            let rest = String.trim (String.sub part e (n - e)) in
            let rest =
              if rest <> "" && rest.[0] = ',' then
                String.trim (String.sub rest 1 (String.length rest - 1))
              else rest
            in
            Some { key = String.sub part (p + 1) (e - p - 1); prefix; locator = rest; suppress }

  (* The paragraph's text with every paper construct replaced by a sentinel, and the constructs.
     [line_of] maps an offset, asked in increasing order, to its line. *)
  let protect ~add s line_of =
    let s =
      if Text.contains s sentinel then Text.replace_all s ~sub:sentinel ~by:"\u{FFFD}" else s
    in
    let n = String.length s in
    let b = Buffer.create (n + 16) in
    let found = ref [] and count = ref 0 in
    let emit orig v =
      if !count >= 6400 then Buffer.add_string b orig
      else begin
        Buffer.add_string b sentinel;
        Buffer.add_utf_8_uchar b (Uchar.of_int (0xE000 + !count));
        found := (v, orig) :: !found;
        incr count
      end
    in
    (* The closing $ of inline math at or after each offset: not after a space or a backslash,
       not before a digit. *)
    let closer = Array.make (n + 1) (-1) in
    for j = n - 1 downto 0 do
      closer.(j) <-
        (if s.[j] = '`' then -1 (* math never runs into a code span *)
         else if
           s.[j] = '$'
           && j > 0
           && (not (ascii_space s.[j - 1]))
           && s.[j - 1] <> '\\'
           && s.[j - 1] <> '$'
           && not (j + 1 < n && (ascii_digit s.[j + 1] || s.[j + 1] = '$'))
         then j
         else closer.(j + 1))
    done;
    let no_more_display = ref false in
    let i = ref 0 in
    while !i < n do
      let c = s.[!i] in
      match c with
      | '\\' ->
          Buffer.add_char b c;
          if !i + 1 < n then Buffer.add_char b s.[!i + 1];
          i := !i + 2
      | '`' ->
          let j = ref !i in
          while !j < n && s.[!j] = '`' do
            incr j
          done;
          let len = !j - !i in
          (* The next run of exactly [len] backticks closes the span. *)
          let rec close k =
            match String.index_from_opt s k '`' with
            | None -> None
            | Some a ->
                let e = ref a in
                while !e < n && s.[!e] = '`' do
                  incr e
                done;
                if !e - a = len then Some !e else close !e
          in
          let e = match close !j with Some e -> e | None -> !j in
          Buffer.add_substring b s !i (e - !i);
          i := e
      | '<' ->
          let j = ref (!i + 1) in
          while !j < n && s.[!j] <> '>' && s.[!j] <> '<' && not (ascii_space s.[!j]) do
            incr j
          done;
          if !j < n && s.[!j] = '>' && !j > !i + 1 then begin
            Buffer.add_substring b s !i (!j + 1 - !i);
            i := !j + 1
          end
          else (
            Buffer.add_char b c;
            incr i)
      | ']' when !i + 1 < n && s.[!i + 1] = '(' ->
          (* A link's destination is no place for citations. *)
          let j = ref (!i + 2) and depth = ref 1 in
          while !j < n && !depth > 0 do
            (match s.[!j] with '(' -> incr depth | ')' -> decr depth | _ -> ());
            incr j
          done;
          Buffer.add_substring b s !i (!j - !i);
          i := !j
      | '$' ->
          let display = !i + 1 < n && s.[!i + 1] = '$' in
          if display then begin
            let close = if !no_more_display then None else Text.find ~from:(!i + 2) s "$$" in
            match close with
            | Some e when e > !i + 2 ->
                let line = line_of !i in
                let tex = String.trim (String.sub s (!i + 2) (e - !i - 2)) in
                emit (String.sub s !i (e + 2 - !i)) (Math { tex; display = true; line });
                i := e + 2
            | _ ->
                if close = None then no_more_display := true;
                Buffer.add_string b "$$";
                i := !i + 2
          end
          else if !i + 1 < n && not (ascii_space s.[!i + 1]) then begin
            let e = closer.(!i + 1) in
            if e > !i + 1 then begin
              let line = line_of !i in
              emit
                (String.sub s !i (e + 1 - !i))
                (Math { tex = String.sub s (!i + 1) (e - !i - 1); display = false; line });
              i := e + 1
            end
            else (
              Buffer.add_char b c;
              incr i)
          end
          else (
            Buffer.add_char b c;
            incr i)
      | '[' when !i + 1 < n && s.[!i + 1] = '^' -> (
          match note_label s (!i + 2) with
          | Some e ->
              let line = line_of !i in
              emit
                (String.sub s !i (e + 1 - !i))
                (Note { label = String.sub s (!i + 2) (e - !i - 2); line });
              i := e + 1
          | None ->
              Buffer.add_char b c;
              incr i)
      | '[' -> (
          let j = ref (!i + 1) in
          while !j < n && s.[!j] <> ']' && s.[!j] <> '[' do
            incr j
          done;
          let group =
            if
              !j < n
              && s.[!j] = ']'
              && not (!j + 1 < n && (s.[!j + 1] = '(' || s.[!j + 1] = '[' || s.[!j + 1] = ':'))
            then
              let inner = String.sub s (!i + 1) (!j - !i - 1) in
              if not (String.contains inner '@') then None
              else
                let parts = List.map cite_part (String.split_on_char ';' inner) in
                if List.for_all Option.is_some parts then Some (List.map Option.get parts) else None
            else None
          in
          match group with
          | None ->
              Buffer.add_char b c;
              incr i
          | Some items ->
              let line = line_of !i in
              let orig = String.sub s !i (!j + 1 - !i) in
              let refs, cites = List.partition (fun (ct : cite) -> ref_kind ct.key <> None) items in
              if cites = [] then
                emit orig
                  (Ref
                     {
                       refs =
                         List.map (fun (ct : cite) -> (Option.get (ref_kind ct.key), ct.key)) refs;
                       line;
                     })
              else begin
                if refs <> [] then
                  add line "A bracket mixes citations and cross-references."
                    "Cite sources as [@key; @other] and refer to figures, tables, equations and \
                     sections outside the brackets, as @fig:id.";
                emit orig (Cite { items = cites; narrative = false; line })
              end;
              i := !j + 1)
      | '@'
        when (!i = 0
             || not
                  (key_char s.[!i - 1]
                  || match s.[!i - 1] with '@' | '.' | '/' | ':' | '-' | '\\' -> true | _ -> false)
             )
             && key_end s (!i + 1) > !i + 1 -> (
          let e = key_end s (!i + 1) in
          let key = String.sub s (!i + 1) (e - !i - 1) in
          let line = line_of !i in
          match ref_kind key with
          | Some k ->
              emit (String.sub s !i (e - !i)) (Ref { refs = [ (k, key) ]; line });
              i := e
          | None ->
              (* @key [p. 12]: a locator in brackets right after. *)
              let loc =
                if e + 1 < n && s.[e] = ' ' && s.[e + 1] = '[' then (
                  let k = ref (e + 2) in
                  while !k < n && not (List.mem s.[!k] [ ']'; '['; '@'; '\n' ]) do
                    incr k
                  done;
                  if !k < n && s.[!k] = ']' && not (!k + 1 < n && s.[!k + 1] = '(') then
                    Some (String.trim (String.sub s (e + 2) (!k - e - 2)), !k + 1)
                  else None)
                else None
              in
              let locator, stop = match loc with Some (l, st) -> (l, st) | None -> ("", e) in
              emit
                (String.sub s !i (stop - !i))
                (Cite
                   {
                     items = [ { key; prefix = ""; locator; suppress = false } ];
                     narrative = true;
                     line;
                   });
              i := stop)
      | c ->
          Buffer.add_char b c;
          incr i
    done;
    (Buffer.contents b, Array.of_list (List.rev !found))

  (* A sentinel at [i]: its construct's index. *)
  let sentinel_at s i found =
    if Text.at s i sentinel && i + 3 < String.length s then
      let cp, len = Utf8.decode s (i + 3) in
      let k = cp - 0xE000 in
      if k >= 0 && k < Array.length found then Some (k, 3 + len) else None
    else None

  (* Text with its sentinels back to the source they replaced. *)
  let restore found s =
    if not (Text.contains s sentinel) then s
    else
      let b = Buffer.create (String.length s) in
      let n = String.length s in
      let rec go i =
        if i < n then
          match sentinel_at s i found with
          | Some (k, len) ->
              Buffer.add_string b (snd found.(k));
              go (i + len)
          | None ->
              Buffer.add_char b s.[i];
              go (i + 1)
      in
      go 0;
      Buffer.contents b

  let rec merge = function
    | Text a :: Text b :: rest -> merge (Text (a ^ b) :: rest)
    | x :: rest -> x :: merge rest
    | [] -> []

  let rec tidy l =
    merge l
    |> List.filter_map (function
      | Text "" -> None
      | Text t -> Some (Text (tie t))
      | Emph l -> Some (Emph (tidy l))
      | Strong l -> Some (Strong (tidy l))
      | Link { target; text } -> Some (Link { target; text = tidy text })
      | x -> Some x)

  type pcx = { icx : ictx; padd : int -> string -> string -> unit }

  (* Parsed inline nodes as the paper's inlines; [line] is the block's. *)
  let rec convert_nodes p found line nd =
    let out = ref [] in
    let push x = out := x :: !out in
    let split t =
      let n = String.length t in
      let b = Buffer.create n in
      let flush () =
        if Buffer.length b > 0 then begin
          push (Text (Buffer.contents b));
          Buffer.clear b
        end
      in
      let rec go i =
        if i < n then
          match sentinel_at t i found with
          | Some (k, len) ->
              flush ();
              push (fst found.(k));
              go (i + len)
          | None ->
              Buffer.add_char b t.[i];
              go (i + 1)
      in
      go 0;
      flush ()
    in
    iter_children
      (fun c ->
        match c.ik with
        | Txt t | Typo t | Raw_html t -> split t
        | Brk -> push (Text " ")
        | Code t -> push (Code (restore found t))
        | Emph lv ->
            let inner = convert_nodes p found line c in
            push (if lv >= 2 then Strong inner else Emph inner)
        | Lnk d -> push (Link { target = restore found d; text = convert_nodes p found line c })
        | Auto (u, l) -> push (Link { target = u; text = [ Text l ] })
        | Img _ ->
            p.padd line "An image stands inside a paragraph."
              "Put each figure in a paragraph of its own: ![Caption.](images/x.png){#fig:id}."
        | Fnref id -> push (Note { label = id; line })
        | Check _ | Root -> ())
      nd;
    List.rev !out

  (* One text's inlines: [lines] gives the line of each of its source lines, in order. *)
  let inlines p text (lines : int array) =
    let line = if Array.length lines > 0 then lines.(0) else 1 in
    let pos = ref 0 and k = ref 0 in
    let line_of off =
      while !pos < off && !pos < String.length text do
        if text.[!pos] = '\n' then incr k;
        incr pos
      done;
      if !k < Array.length lines then lines.(!k) else line
    in
    let s, found = protect ~add:p.padd text line_of in
    let root = parse_inlines p.icx s in
    (root, found, line)

  let inline_list p text lines =
    let root, found, line = inlines p text lines in
    tidy (convert_nodes p found line root)

  (* ── Blocks ── *)

  (* A caption line: [: Caption. {#tbl:id}]. *)
  let caption_line l =
    let t = go_trim l in
    if t = ":" || String.starts_with ~prefix:": " t then
      Some (String.trim (String.sub t 1 (String.length t - 1)))
    else None

  type piece = B of block | Cap of inline list * attr option * int

  let caption p text line =
    match trailing_attr text with
    | Some (t, a) -> (inline_list p t [| line |], Some a)
    | None -> (inline_list p text [| line |], None)

  let table_of p (line, align, head, rows) =
    let cell l c = if c = "" then [] else inline_list p c [| l |] in
    let head = List.map (cell line) head in
    let rows = List.mapi (fun k r -> List.map (cell (line + 2 + k)) r) rows in
    { align; head; rows }

  let rec blocks_of p found_defs (kids : bn list) : piece list =
    List.concat_map
      (fun k ->
        match k.bk with
        | Heading_b (lv, raw) -> [ B (heading p k.bline lv raw) ]
        | Setext lv -> [ B (heading p k.bline lv (join_lines (List.rev k.blines))) ]
        | Para_b when k.blines = [] -> []
        | Para_b -> para p (List.rev k.blines)
        | Hr _ ->
            p.padd k.bline "A rule does not belong in a paper."
              "Start a new section with a # heading, or leave the line out.";
            []
        | Footdef (label, text) ->
            found_defs := (label, k.bline) :: !found_defs;
            [
              B
                {
                  kind = Footnote { label; text = inline_list p text [| k.bline |] };
                  line = k.bline;
                };
            ]
        | Quote ->
            [
              B
                {
                  kind = Quote (flatten p (blocks_of p found_defs (List.rev k.kids)));
                  line = k.bline;
                };
            ]
        | Lst { ordered; _ } ->
            let items =
              List.map
                (fun it -> flatten p (blocks_of p found_defs (List.rev it.kids)))
                (List.rev k.kids)
            in
            [ B { kind = List { ordered; items }; line = k.bline } ]
        | Fence _ | Icode | Html_b _ ->
            [
              B
                {
                  kind =
                    Listing { info = ""; text = String.concat "\n" (List.rev_map fst k.blines) };
                  line = k.bline;
                };
            ]
        | Doc | Item _ -> blocks_of p found_defs (List.rev k.kids))
      kids

  and heading p line lv raw =
    let raw, a = match trailing_attr raw with Some (t, a) -> (t, Some a) | None -> (raw, None) in
    if lv > 3 then
      p.padd line
        (Printf.sprintf "Heading level %d is too deep." lv)
        "Use #, ## and ### for sections, subsections and subsubsections.";
    let id = Option.bind a (fun a -> a.id) in
    (match id with
    | Some i when ref_kind i <> Some Sec && i <> "appendix" ->
        p.padd line
          (Printf.sprintf "Section label %s does not start with sec:." (go_quote i))
          "Label sections {#sec:name}, so @sec:name refers to them."
    | _ -> ());
    {
      kind =
        Heading
          {
            level = lv;
            text = inline_list p raw [| line |];
            id;
            numbered = not (Option.fold ~none:false ~some:(fun a -> a.unnumbered) a);
          };
      line;
    }

  and para p (ls : (string * int) list) =
    let lines_of ls = Array.of_list (List.map snd ls) in
    let plain ls =
      match ls with
      | [] -> []
      | (_, line) :: _ -> (
          let text = join_lines ls in
          (* A figure: an image alone, with its attributes after it. *)
          let figure =
            match trailing_attr text with
            | Some (t, a) when String.starts_with ~prefix:"![" (String.trim t) -> Some (t, Some a)
            | _ when String.starts_with ~prefix:"![" (String.trim text) -> Some (text, None)
            | _ -> None
          in
          let as_para () = [ B { kind = Para (inline_list p text (lines_of ls)); line } ] in
          match figure with
          | None -> (
              match ls with
              | [ (l, _) ] when caption_line l <> None ->
                  let c, a = caption p (Option.get (caption_line l)) line in
                  [ Cap (c, a, line) ]
              | _ -> as_para ())
          | Some (t, a) -> (
              let root, found, _ = inlines p t (lines_of ls) in
              match root.first with
              | Some ({ ik = Img (src, _); _ } as img) when img.next = None ->
                  let caption = tidy (convert_nodes p found line img) in
                  [
                    B
                      {
                        kind =
                          Figure
                            {
                              src = restore found src;
                              caption;
                              id = Option.bind a (fun a -> a.id);
                              pairs = Option.fold ~none:[] ~some:(fun a -> a.pairs) a;
                            };
                        line;
                      };
                  ]
              | _ -> as_para ()))
    in
    (* A caption line leading or closing a table goes with it. *)
    let first_cap, rest =
      match ls with
      | (l, line) :: rest when rest <> [] && caption_line l <> None -> (Some (l, line), rest)
      | _ -> (None, ls)
    in
    let rest, last_cap =
      match List.rev rest with
      | (l, line) :: before when before <> [] && caption_line l <> None ->
          (List.rev before, Some (l, line))
      | _ -> (rest, None)
    in
    match split_table rest with
    | _, None -> plain ls
    | pre, Some t ->
        let cap =
          match (first_cap, last_cap) with Some c, _ | None, Some c -> Some c | None, None -> None
        in
        let before = plain pre in
        let table = table_of p t in
        let tline = (fun (l, _, _, _) -> l) t in
        let caption, id =
          match cap with
          | Some (l, line) ->
              let c, a = caption p (Option.get (caption_line l)) line in
              (c, Option.bind a (fun a -> a.id))
          | None -> ([], None)
        in
        before @ [ B { kind = Table { table; caption; id }; line = tline } ]

  (* Caption lines of their own join the table before or after them. *)
  and flatten p pieces =
    let rec go acc = function
      | [] -> List.rev acc
      | Cap (c, a, line) :: rest -> (
          let id = Option.bind a (fun a -> a.id) in
          match (acc, rest) with
          | { kind = Table ({ caption = []; _ } as t); line = tl } :: acc', _ ->
              go ({ kind = Table { t with caption = c; id }; line = tl } :: acc') rest
          | _, B { kind = Table ({ caption = []; _ } as t); line = tl } :: rest' ->
              go ({ kind = Table { t with caption = c; id }; line = tl } :: acc) rest'
          | _ ->
              p.padd line "A caption line stands under no table."
                "Put the caption line : Caption. {#tbl:id} right above or below its table.";
              go acc rest)
      | B b :: rest -> go (b :: acc) rest
    in
    go [] pieces

  (* ── Lines the block parser never sees: display math and fenced blocks ── *)

  type segment = Md of int * int  (** lines from a up to b *) | Out of block

  let segments ~add (ls : string array) first =
    let n = Array.length ls in
    let out = ref [] and from = ref 0 in
    let line k = first + k in
    let push_md a b = if a < b then out := Md (a, b) :: !out in
    let i = ref 0 in
    let lead l =
      let d = indent l in
      if d <= 3 then Some d else None
    in
    while !i < n do
      let l = ls.(!i) in
      match lead l with
      | None -> incr i
      | Some d -> (
          let t = String.sub l d (String.length l - d) in
          match fence_open t 0 with
          | Some (fc, flen) ->
              let info = go_trim (String.sub t flen (String.length t - flen)) in
              let j = ref (!i + 1) in
              while
                !j < n
                && not
                     (match lead ls.(!j) with
                     | Some d' -> closing_fence ls.(!j) d' fc flen
                     | None -> false)
              do
                incr j
              done;
              push_md !from !i;
              let body =
                String.concat "\n" (Array.to_list (Array.sub ls (!i + 1) (min !j n - !i - 1)))
              in
              let word =
                match String.index_opt info ' ' with Some k -> String.sub info 0 k | None -> info
              in
              let after = min n (!j + 1) in
              if word = "chart" then begin
                if !j >= n then
                  add (line !i) "The chart's ``` has no closing fence."
                    "Close the chart's spec with ``` on its own line.";
                (* Its caption: the next line, or the one after a blank line. *)
                let cap_at =
                  if after < n && caption_line ls.(after) <> None then Some after
                  else if
                    after + 1 < n && go_trim ls.(after) = "" && caption_line ls.(after + 1) <> None
                  then Some (after + 1)
                  else None
                in
                let caption, id, next =
                  match cap_at with
                  | Some c -> (
                      let text = Option.get (caption_line ls.(c)) in
                      match trailing_attr text with
                      | Some (t, a) -> (t, a.id, c + 1)
                      | None -> (text, None, c + 1))
                  | None -> ("", None, after)
                in
                out :=
                  Out
                    {
                      kind =
                        Chart
                          { spec = body; spec_line = line (!i + 1); caption = [ Text caption ]; id };
                      line = line !i;
                    }
                  :: !out;
                i := next
              end
              else begin
                out := Out { kind = Listing { info; text = body }; line = line !i } :: !out;
                i := after
              end;
              from := !i
          | None when String.starts_with ~prefix:"$$" t ->
              push_md !from !i;
              let rest = String.sub t 2 (String.length t - 2) in
              let start = !i in
              let buf = Buffer.create 64 in
              let finish tail j =
                let tex = String.trim (Buffer.contents buf) in
                let tail = go_trim tail in
                let id =
                  if tail = "" then None
                  else
                    match trailing_attr tail with
                    | Some ("", a) -> a.id
                    | _ ->
                        add (line j)
                          (Printf.sprintf "Text %s follows a formula's closing $$." (go_quote tail))
                          "Leave only the label after $$: $$ {#eq:id}.";
                        None
                in
                if tex = "" then
                  add (line start) "A display formula is empty."
                    "Write its LaTeX between $$ and $$.";
                out := Out { kind = Equation { tex; id }; line = line start } :: !out
              in
              (match Text.find rest "$$" with
              | Some e ->
                  Buffer.add_string buf (String.sub rest 0 e);
                  finish (String.sub rest (e + 2) (String.length rest - e - 2)) start;
                  i := start + 1
              | None ->
                  Buffer.add_string buf rest;
                  let j = ref (start + 1) and closed = ref false in
                  while (not !closed) && !j < n && go_trim ls.(!j) <> "" do
                    (match Text.find ls.(!j) "$$" with
                    | Some e ->
                        Buffer.add_char buf '\n';
                        Buffer.add_string buf (String.sub ls.(!j) 0 e);
                        finish (String.sub ls.(!j) (e + 2) (String.length ls.(!j) - e - 2)) !j;
                        closed := true
                    | None ->
                        Buffer.add_char buf '\n';
                        Buffer.add_string buf ls.(!j));
                    incr j
                  done;
                  if not !closed then begin
                    add (line start) "A display formula has no closing $$."
                      "Close it with $$ and its label on one line: $$ {#eq:id}.";
                    finish "" start
                  end;
                  i := !j);
              from := !i
          | None -> incr i)
    done;
    push_md !from n;
    List.rev !out

  let rec walk f (bs : block list) =
    List.iter
      (fun b ->
        f b;
        match b.kind with
        | Quote l -> walk f l
        | List { items; _ } -> List.iter (walk f) items
        | _ -> ())
      bs

  let rec inline_iter f l =
    List.iter
      (fun x ->
        f x;
        match x with
        | Emph l | Strong l -> inline_iter f l
        | Link { text; _ } -> inline_iter f text
        | _ -> ())
      l

  let block_inlines (b : block) =
    match b.kind with
    | Heading { text; _ } | Para text | Footnote { text; _ } -> [ text ]
    | Figure { caption; _ } | Chart { caption; _ } -> [ caption ]
    | Table { table; caption; _ } -> (caption :: table.head) @ List.concat table.rows
    | Equation _ | Listing _ | List _ | Quote _ -> []

  let iter_inlines f bs = walk (fun b -> List.iter (inline_iter f) (block_inlines b)) bs

  let read ~lang src =
    let ls = lines (Book.uncommented src) in
    let front, start, fp = front_matter ls in
    let problems = ref [] in
    let add line message hint = problems := ({ line; message; hint } : problem) :: !problems in
    let body = Array.sub ls start (Array.length ls - start) in
    let segs = segments ~add body (start + 1) in
    let refs = Hashtbl.create 4 in
    let parsed =
      List.map
        (function
          | Md (a, b) ->
              `Md (parse_chunk ~book:true (Array.sub body a (b - a)) (start + 1 + a) refs)
          | Out bl -> `Out bl)
        segs
    in
    let icx =
      { q = Book.quotes lang; refs; add = (fun _ _ _ -> ()); open_quotes = [| 0; 0 |]; book = true }
    in
    let p = { icx; padd = add } in
    let defs = ref [] in
    let pieces =
      List.concat_map
        (function `Md doc -> blocks_of p defs (List.rev doc.kids) | `Out bl -> [ B bl ])
        parsed
    in
    (* A chart's caption is inline Markdown too. *)
    let pieces =
      List.map
        (function
          | B ({ kind = Chart ({ caption = [ Text t ]; _ } as c); _ } as b) ->
              B
                {
                  b with
                  kind =
                    Chart { c with caption = (if t = "" then [] else inline_list p t [| b.line |]) };
                }
          | x -> x)
        pieces
    in
    let blocks = flatten p pieces in
    (* Notes: every reference defined, every definition referred to, each defined once. *)
    let used = Hashtbl.create 8 in
    iter_inlines
      (function
        | Note { label; line } ->
            if not (List.mem_assoc label !defs) then
              add line
                (Printf.sprintf "Footnote [^%s] has no definition." label)
                (Printf.sprintf "Define it on a line of its own: [^%s]: The note's text." label);
            Hashtbl.replace used label ()
        | _ -> ())
      blocks;
    let seen = Hashtbl.create 8 in
    List.iter
      (fun (label, line) ->
        if Hashtbl.mem seen label then
          add line
            (Printf.sprintf "Footnote [^%s] is defined twice." label)
            "Define each note once."
        else if not (Hashtbl.mem used label) then
          add line
            (Printf.sprintf "Footnote [^%s] is never referred to." label)
            (Printf.sprintf "Refer to it with [^%s] where it belongs, or delete it." label);
        Hashtbl.replace seen label ())
      (List.rev !defs);
    let problems =
      List.stable_sort
        (fun (a : problem) (b : problem) -> compare a.line b.line)
        (fp @ List.rev !problems)
    in
    { front; blocks; problems }

  let rec plain l =
    String.concat ""
      (List.map
         (function
           | Text t -> t
           | Code t -> t
           | Emph l | Strong l -> plain l
           | Link { text; _ } -> plain text
           | Math { tex; _ } -> tex
           | Cite _ | Ref _ | Note _ -> "")
         l)
end

(* ── Sample text ── *)

type issue = { message : string; hint : string }

let fillers =
  [
    "lorem ipsum";
    "dolor sit amet";
    "john doe";
    "jane doe";
    "acme";
    "123 main st";
    "your name here";
    "company name";
    "test@test";
    "foo bar";
  ]

(* RE2's \w. *)
let word_byte c = ascii_alnum c || c = '_'

let filler s =
  let n = String.length s in
  let rec at i =
    if i >= n then None
    else if i > 0 && word_byte s.[i - 1] then at (i + 1)
    else
      match
        List.find_opt
          (fun f ->
            let e = i + String.length f in
            Text.at_ci s i f && (e >= n || not (word_byte s.[e])))
          fillers
      with
      | Some f -> Some (String.sub s i (String.length f))
      | None -> at (i + 1)
  in
  at 0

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

let sample ~marks s =
  let out = ref [] in
  (match filler s with
  | Some m ->
      out :=
        {
          message = Printf.sprintf "%s reads as filler." (go_quote m);
          hint =
            "Write sample content a real buyer would have: real-sounding names, places and numbers \
             they replace with their own.";
        }
        :: !out
  | None -> ());
  if shouts s then
    out :=
      {
        message = "A long run of capitals shouts.";
        hint = "Write it in sentence case; the theme sets headings apart.";
      }
      :: !out;
  let allowed = Array.to_list (Utf8.code_points marks) in
  let n = String.length s in
  let rec emoji i =
    if i < n then
      let cp, l = Utf8.decode s i in
      (* Pictographs and emoji live from the miscellaneous technical block on; the other symbols
         below it are typography a template needs: ° for temperatures, №, ©, ®, ™. *)
      if is_so cp && cp >= 0x2300 && not (List.mem cp allowed) then
        out :=
          {
            message = Printf.sprintf "'%s' is an emoji or symbol." (String.sub s i l);
            hint = "Leave pictographs out; a template reads as made by hand without them.";
          }
          :: !out
      else emoji (i + l)
  in
  emoji 0;
  List.rev !out

(* ── Tests (Go lfm's markup tests, ported) ── *)

let docs = [ "title"; "columns"; "form"; "signature"; "center" ]
let parse_doc ?(lang = "en") src = parse ~lang ~directives:docs (lines src)

let clean ?lang src =
  match parse_doc ?lang src with
  | bl, [] -> bl
  | _, p :: _ -> failwith (Printf.sprintf "line %d: %s" p.line p.message)

let kind_name b =
  match b.kind with
  | Para _ -> "p"
  | Heading _ -> "h"
  | Title _ -> "title"
  | Subtitle _ -> "subtitle"
  | List _ -> "list"
  | Table _ -> "table"
  | Image _ -> "image"
  | Page_break -> "break"
  | Ornament -> "ornament"
  | Box _ -> "box"
  | Columns _ -> "columns"
  | Form _ -> "form"
  | Signature _ -> "signature"

let kinds = List.map kind_name

let has (ps : problem list) text =
  List.exists (fun (p : problem) -> Text.contains p.message text) ps

let lines_of (ps : problem list) = List.map (fun (p : problem) -> p.line) ps

let text_of b =
  match b.kind with Para i | Heading (_, i) | Title i | Subtitle i -> plain i | _ -> ""

let%test "front matter without a leading rule is body" =
  front_matter (lines "title: Invoice\n\nText") = ([], 0, []) && front_matter [||] = ([], 0, [])

let%test "unclosed front matter is reported at line one and takes every line" =
  let ls = lines "---\ntitle: Invoice\n\nText" in
  match front_matter ls with
  | [], start, [ p ] ->
      start = Array.length ls && p.line = 1 && Text.contains p.message "no closing ---"
  | _ -> false

let%test "front matter lines that are not key: value are reported" =
  let settings, start, ps =
    front_matter (lines "---\ntitle: Invoice\njust words\n\n: no key\n---\nBody")
  in
  start = 6
  && settings = [ { key = "title"; value = "Invoice"; line = 2 } ]
  && lines_of ps = [ 3; 5 ]
  && (List.hd ps).message = {|Front matter line "just words" is not key: value.|}

let%test "front matter keys are lowercased and quotes trimmed, CRLF read as LF" =
  let settings, _, ps =
    front_matter (lines "---\r\n  Title :  \"Hello: World\"  \r\nFooter: Page 1\r\n---\r\n")
  in
  ps = []
  && Option.map (fun s -> s.value) (setting "title" settings) = Some "Hello: World"
  && Option.map (fun s -> s.value) (setting "footer" settings) = Some "Page 1"

let%test "front matter keeps keys in line order, a repeated key at its last line" =
  let settings, _, _ =
    front_matter (lines "---\nzeta: 1\nalpha: 2\nmid: 3\nbeta: 4\nzeta: 5\n---")
  in
  List.map (fun s -> (s.key, s.value)) settings
  = [ ("alpha", "2"); ("mid", "3"); ("beta", "4"); ("zeta", "5") ]

let%test "front matter and body after a byte order mark" =
  (match front_matter (lines "\u{FEFF}---\ntitle: Invoice\n---\nBody") with
    | [ { value = "Invoice"; _ } ], 3, [] -> true
    | _ -> false)
  && kinds (fst (parse_doc "\u{FEFF}# Heading")) = [ "h" ]

let%test "lines split CRLF" = lines "a\r\nb\nc" = [| "a"; "b"; "c" |]

let%test "CRLF input reads like LF" =
  let src = "# Title\n\nOne line\nnext line\n\n- a\n- b\n\n::: center\nMiddle\n:::\n" in
  let lf = clean src and crlf = clean (Text.replace_all src ~sub:"\n" ~by:"\r\n") in
  lf = crlf && kinds lf = [ "h"; "p"; "list"; "p" ]

let%test "blocks carry their file lines" =
  match parse ~first_line:11 ~lang:"en" ~directives:docs [| ""; "# Heading"; ""; "Text" |] with
  | [ a; b ], [] -> a.line = 12 && b.line = 14
  | _ -> false

let%test "a title directive gives a title and a subtitle; a third line is a problem" =
  let bl = clean "::: title\nAnnual report\n\nFiscal year 2026\n:::\nBody" in
  kinds bl = [ "title"; "subtitle"; "p" ]
  && text_of (List.hd bl) = "Annual report"
  && List.map (fun (b : block) -> b.line) bl = [ 2; 4; 6 ]
  &&
  match parse_doc "::: title\nOne\nTwo\nThree\n:::" with
  | _, [ p ] -> p.line = 4 && Text.contains p.message "one line of title"
  | _ -> false

let%test "columns split on +++ lines, with their shares" =
  match clean "::: columns 1 2\nLeft\n+++\n## Right\n\nMore\n:::" with
  | [ { kind = Columns { cols = [ _; right ]; widths = [ 1.; 2. ] }; _ } ] ->
      kinds right = [ "h"; "p" ] && List.map (fun (b : block) -> b.line) right = [ 4; 6 ]
  | _ -> false

let%test "columns without shares are equal" =
  match clean "::: columns\nA\n+++\nB\n+++\nC\n:::" with
  | [ { kind = Columns { widths; _ }; _ } ] -> widths = [ 1.; 1.; 1. ]
  | _ -> false

let%test "malformed columns are problems, and widths still match the columns" =
  List.for_all
    (fun (src, want) ->
      match parse_doc src with
      | { kind = Columns { cols; widths }; _ } :: _, ps ->
          has ps want && List.length cols = List.length widths
      | _ -> false)
    [
      ("::: columns\nOnly one\n:::", "Columns hold 1 columns.");
      ("::: columns\nA\n+++\nB\n+++\nC\n+++\nD\n:::", "Columns hold 4 columns.");
      ("::: columns 1 x\nA\n+++\nB\n:::", {|Column share "x" is not a number.|});
      ("::: columns 1 0\nA\n+++\nB\n:::", {|Column share "0" is not a number.|});
      ("::: columns 1 NaN\nA\n+++\nB\n:::", {|Column share "NaN" is not a number.|});
      ("::: columns 1 2 3\nA\n+++\nB\n:::", "Columns name 3 widths for 2 columns.");
    ]

let%test "a form splits label and value at the first colon" =
  (match clean "::: form\nName: ==Jane Smith==\n\nDate: 1 May 2026\nNotes\n:::" with
    | [ { kind = Form [ name; _; notes ]; _ } ] ->
        plain name.label = "Name"
        && (match name.value with
          | [ { fill = true; text = "Jane Smith"; _ } ] -> true
          | _ -> false)
        && plain notes.label = "Notes"
        && notes.value = []
    | _ -> false)
  && has (snd (parse_doc "::: form\n\n:::")) "::: form has no lines."

let%test "a signature keeps whole lines as labels, three at most" =
  (match clean "::: signature\nPlace: date\nSigned\n:::" with
    | [ { kind = Signature [ a; _ ]; _ } ] -> plain a.label = "Place: date" && a.value = []
    | _ -> false)
  && has (snd (parse_doc "::: signature\nA\nB\nC\nD\n:::")) "at most three lines"

let%test "center marks every inner block" =
  let bl = clean "Before\n\n::: center\n# Welcome\n\nTo the club\n:::\n\nAfter" in
  kinds bl = [ "p"; "h"; "p"; "p" ]
  && List.map (fun (b : block) -> b.center) bl = [ false; true; true; false ]

let%test "a directive not allowed here is a problem naming the allowed ones, its content dropped" =
  match parse_doc "::: notes\nHidden\n:::\nAfter" with
  | [ b ], [ p ] ->
      p.line = 1
      && p.message = "Directive ::: notes is unknown here."
      && p.hint = "Use ::: title, ::: columns, ::: form, ::: signature, ::: center."
      && text_of b = "After"
  | _ -> false

let%test "an allowed directive the office profile does not know is a problem" =
  has
    (snd (parse ~lang:"en" ~directives:[ "aside" ] (lines "::: aside\nx\n:::")))
    "Directive ::: aside is unknown."

let%test "an unclosed directive is reported once and read to the end" =
  match parse_doc "Before\n\n::: center\nNever closed\n\nStill centered" with
  | bl, [ p ] ->
      p.line = 3
      && p.message = "::: center has no closing :::."
      && kinds bl = [ "p"; "p"; "p" ]
      && List.map (fun (b : block) -> b.center) bl = [ false; true; true ]
  | _ -> false

let%test "nested directives close in order" =
  match clean "::: columns\n::: center\nLeft\n:::\n+++\n::: form\nName: x\n:::\n:::\nAfter" with
  | [ { kind = Columns { cols = [ [ left ]; [ form ] ]; _ }; _ }; after ] ->
      left.center && kind_name form = "form" && after.line = 10
  | _ -> false

let%test "text then --- is a setext heading in a document" =
  match clean "Intro line\n---" with [ { kind = Heading (2, _); _ } ] -> true | _ -> false

let%test "--- is a page break at its line; * * *, *** and ___ are ornaments" =
  (match clean "---\n\nA" with [ { kind = Page_break; line = 1; _ }; _ ] -> true | _ -> false)
  && kinds (clean "A\n\n* * *\n\nB\n\n___") = [ "p"; "ornament"; "p"; "ornament" ]
  && (match clean "A\n\n---\n\nB" with
    | [ _; { kind = Page_break; line = 3; _ }; _ ] -> true
    | _ -> false)
  && kinds (clean "- item\n\n***") = [ "list"; "ornament" ]

let%test "a table followed by --- keeps its table and breaks the page, as goldmark" =
  kinds (clean "| a | b |\n|---|---|\n| 1 | 2 |\n---\nNext") = [ "table"; "break"; "p" ]

let%test "headings deeper than three are clamped and reported" =
  match parse_doc "#### Deep\n\n###### Deeper" with
  | bl, ps ->
      lines_of ps = [ 1; 3 ]
      && Text.contains (List.hd ps).message "Heading level 4"
      && List.for_all (fun b -> match b.kind with Heading (3, _) -> true | _ -> false) bl

let%test "code blocks and raw HTML are refused at their lines" =
  List.for_all
    (fun (src, line, want) ->
      match snd (parse_doc src) with
      | p :: _ -> p.line = line && Text.contains p.message want
      | [] -> false)
    [
      ("Text\n\n```\ncode\n```", 4, "Code blocks");
      ("Text\n\n    indented code", 3, "Code blocks");
      ("<div>\nhello\n</div>", 1, "Raw HTML");
      ("Some <b>bold</b> text", 1, "Raw HTML");
    ]

let%test "an image alone is a figure, sized by an mm or % title" =
  List.for_all
    (fun (src, size) ->
      match clean src with
      | [ { kind = Image { src = "images/map.png"; size = s; _ }; _ } ] -> s = size
      | _ -> false)
    [
      ("![Map of the site](images/map.png)", Fit);
      ({|![Map](images/map.png "80mm")|}, Mm 80.);
      ({|![Map](images/map.png "50 %")|}, Share 0.5);
      ({|![Map](images/map.png "a caption")|}, Fit);
    ]
  &&
  match clean "![Map of the site](a.png)" with
  | [ { kind = Image { alt; _ }; _ } ] -> alt = "Map of the site"
  | _ -> false

let%test "an image inside text is refused" =
  match parse_doc "See ![map](a.png) here" with
  | [ { kind = Para _; _ } ], [ p ] -> p.message = "Images go on a line of their own."
  | _ -> false

let%test "inline styles: bold, italic, links, autolinks, code" =
  match
    clean "Plain **bold** *italic* [site](https://example.org) <https://x.org> `code` <me@x.org>"
  with
  | [ { kind = Para ins; _ } ] ->
      List.exists (fun x -> x.bold && x.text = "bold") ins
      && List.exists (fun x -> x.italic && x.text = "italic") ins
      && List.exists (fun x -> x.link = Some "https://example.org" && x.text = "site") ins
      && List.exists (fun x -> x.link = Some "https://x.org" && x.text = "https://x.org") ins
      && List.exists (fun x -> x.link = Some "mailto:me@x.org" && x.text = "me@x.org") ins
      && Text.contains (plain ins) "code"
  | _ -> false

let%test "a backslash escape shows the character, not the backslash" =
  text_of (List.hd (clean {|\*not emphasis\* and a \| pipe|})) = "*not emphasis* and a | pipe"

let%test "what a list item cannot hold is a problem at its line, and the item keeps its text" =
  let msg = "A list item holds text and lists only." in
  List.for_all
    (fun (src, want) ->
      match parse_doc src with
      | [ { kind = List { items = it :: _; _ }; _ } ], ps ->
          plain it.inlines = "item"
          && List.map (fun (p : problem) -> (p.line, p.message)) ps = [ (want, msg) ]
      | _ -> false)
    [
      ("- item\n\n  ## Heading", 3);
      ("- item\n\n  | a | b |\n  |---|---|\n  | 1 | 2 |", 3);
      ("- item\n\n  > quoted", 3);
      ("- item\n\n  ![Map](map.png)", 3);
      ("- item\n\n  ***", 3);
    ]
  &&
  match parse_doc "- item\n\n  ```\n  code\n  ```" with
  | [ { kind = List _; _ } ], [ p ] -> p.line = 4 && Text.contains p.message "Code blocks"
  | _ -> false

let%test "character references decode in text and link targets, never in code" =
  (match
     clean {|Fish &amp; chips &copy; &#8364;5 &#x41; &bogus; \&amp; `&amp;` [a](x?a=1&amp;b=2)|}
   with
    | [ { kind = Para ins; _ } ] ->
        plain ins = "Fish & chips \u{A9} \u{20AC}5 A &bogus; &amp; &amp; a"
        && List.exists (fun x -> x.link = Some "x?a=1&b=2") ins
    | _ -> false)
  && text_of (List.hd (clean "&quot;plain&quot;")) = "\"plain\""
  && text_of (List.hd (clean "&#0; &#xD800;")) = "\u{FFFD} \u{FFFD}"

let%test "a source line break is a line break in the paragraph" =
  text_of (List.hd (clean "Main Street 1\n12345 Town")) = "Main Street 1\n12345 Town"

let%test "lists flatten their levels; tasks are checkboxes; a fourth level is a problem" =
  (match clean "- [ ] open\n- [x] done\n  - nested\n    - deeper" with
    | [ { kind = List { ordered = false; items = [ a; b; c; d ] }; _ } ] ->
        a.check && (not a.checked) && b.checked && c.level = 1 && d.level = 2
        && plain a.inlines = "open"
    | _ -> false)
  && (match clean "1. a\n2. b" with
    | [ { kind = List { ordered = true; _ }; _ } ] -> true
    | _ -> false)
  && has (snd (parse_doc "- a\n  - b\n    - c\n      - d")) "Lists nest at most three levels."

let%test "a quote is a box of blocks" =
  match clean "> Note\n>\n> - item" with
  | [ { kind = Box ch; _ } ] -> kinds ch = [ "p"; "list" ]
  | _ -> false

let%test "a table keeps alignments, head and rows" =
  match clean "| Item | Qty | Note |\n|:--|--:|:-:|\n| Tea | 2 | hot |\n| Cake | 10 | |" with
  | [ { kind = Table t; line = 1; _ } ] ->
      t.align = [ Some Left; Some Right; Some Center ]
      && List.length t.head = 3
      && List.length t.rows = 2
      && plain (List.hd (List.nth t.rows 1)) = "Cake"
      && plain (List.nth t.head 1) = "Qty"
  | _ -> false

let%test "fields split marked runs and keep their look" =
  fields [ { (run "Dear ==name==, your ==order== ships.") with bold = true } ]
  = List.map
      (fun (text, fill) -> { (run text) with bold = true; fill })
      [ ("Dear ", false); ("name", true); (", your ", false); ("order", true); (" ships.", false) ]
  && fields [ run "==only==" ] = [ { (run "only") with fill = true } ]
  && fields [ run "===x===" ] = [ run "="; { (run "x") with fill = true }; run "=" ]

let%test "fields leave unmarked runs" =
  let rs = [ run "a == b"; run "plain"; { (run "==x==") with break = true }; run "====" ] in
  fields rs = rs

let%test "fields in a paragraph are fills" =
  match clean "Pay ==€ 120== by ==date==" with
  | [ { kind = Para ins; _ } ] ->
      List.filter_map (fun x -> if x.fill then Some x.text else None) ins = [ "€ 120"; "date" ]
  | _ -> false

let%test "ties keep together what belongs together" =
  let nb = "\u{A0}" in
  List.for_all
    (fun (i, want) -> tie i = want)
    [
      ("5 kg of flour", "5" ^ nb ^ "kg of flour");
      ("costs 12 €", "costs 12" ^ nb ^ "€");
      ("at 10 Uhr.", "at 10" ^ nb ^ "Uhr.");
      ("5 %", "5" ^ nb ^ "%");
      ("5 kgs", "5 kgs");
      ("5 mice", "5 mice");
      ("z. B. heute", "z." ^ nb ^ "B. heute");
      ("Musikverein e. V.", "Musikverein e." ^ nb ^ "V.");
      ("nach § 14 BGB", "nach §" ^ nb ^ "14 BGB");
      ("Nr. 5 und S. 12", "Nr." ^ nb ^ "5 und S." ^ nb ^ "12");
      ("am 1. Dezember", "am 1." ^ nb ^ "Dezember");
      ("Kapitel 1. dann", "Kapitel 1. dann");
      ("nospace", "nospace");
      ("Seite 2 von 3", "Seite 2 von 3");
      ("(z. B. 5 kg)", "(z." ^ nb ^ "B. 5" ^ nb ^ "kg)");
      ("price 3 EUR and 4 m.", "price 3" ^ nb ^ "EUR and 4" ^ nb ^ "m.");
      ("12 kg of compost at 7:30 pm", "12" ^ nb ^ "kg of compost at 7:30" ^ nb ^ "pm");
    ]

let%test "paragraph text is tied" =
  text_of (List.hd (clean "Due by 1. Dezember, 5 kg")) = "Due by 1.\u{A0}Dezember, 5\u{A0}kg"

let%test "quotes, dashes and ellipses follow the language" =
  List.for_all
    (fun (lang, want) -> text_of (List.hd (clean ~lang {|"Hi" 'you' it's -- ... ---|})) = want)
    [
      ("en", "“Hi” ‘you’ it’s – … —");
      ("en-GB", "“Hi” ‘you’ it’s – … —");
      ("de", "„Hi“ ‚you‘ it’s – … —");
      ("de-AT", "„Hi“ ‚you‘ it’s – … —");
      ("fr", "«\u{202F}Hi\u{202F}» ‘you’ it’s – … —");
      ("pl", "„Hi” ‘you’ it’s – … —");
      ("", "“Hi” ‘you’ it’s – … —");
    ]

let cells rows =
  let rows = List.map (fun r -> List.map (fun c -> [ run c ]) (String.split_on_char '|' r)) rows in
  { align = List.map (fun _ -> None) (match rows with r :: _ -> r | [] -> []); head = []; rows }

let%test "numeric columns: amounts, percentages, quantities, tied or not" =
  let t =
    cells [ "Tea|€ 4.50|12 %|(1,200)|ok"; "Cake|1.234,56 EUR|−3|$12|2 kg"; "Pie||7|£ 1 000|x" ]
  in
  List.mapi (fun i _ -> numeric t i) t.align = [ false; true; true; true; false ]
  && (not (numeric (cells [ "|"; "|" ]) 0))
  && (not (numeric t 9))
  && numeric (cells [ tie "12 %"; tie "75 €"; tie "1.234,56 EUR"; tie "2 kg" ]) 0
  && numeric (cells [ "12\u{202F}%" ]) 0

let%test "aligns keep what is written and put figures right" =
  let t =
    { (cells [ "Tea|4|5|x"; "Cake|6|7|y" ]) with align = [ None; None; Some Center; Some Right ] }
  in
  aligns t = [ Left; Right; Center; Right ]

let%test "widths share the table by content" =
  let t =
    {
      (cells [ "A long description of the item that goes on|3"; "short|12" ]) with
      head = [ [ run "Item" ]; [ run "Qty" ] ];
    }
  in
  match widths t with
  | [ a; b ] -> a > b && Float.abs (a +. b -. 1.) < 1e-9 && Float.abs (a -. (39. /. 48.)) < 1e-9
  | _ -> false

let%test "html escapes text and links and nests the looks" =
  let b = Buffer.create 64 in
  html b
    [
      run "a < b & \"c\"";
      { (run "bold") with bold = true; italic = true };
      { (run "fill") with fill = true };
      { (run "x") with link = Some {|https://e.org/?a=1&b="2"|} };
      { (run "next") with break = true };
    ];
  Buffer.contents b
  = {|a &lt; b &amp; &#34;c&#34;<em><strong>bold</strong></em><span class="fill">fill</span><a href="https://e.org/?a=1&amp;b=&#34;2&#34;">x</a><br>next|}

let%test "plain joins runs with line breaks" =
  plain [ run "a"; { (run "b") with bold = true }; line_break; run "c" ] = "ab\nc"

let%test "sample flags filler, by the words as written" =
  (match sample ~marks:"" "Contact John Doe at Acme" with
    | [ i ] -> i.message = {|"John Doe" reads as filler.|}
    | _ -> false)
  && List.length (sample ~marks:"" "Lorem ipsum dolor") = 1
  && sample ~marks:"" "Maria Keller, Lindenweg 4, Bremen" = []

let%test "sample flags shouting, not acronyms" =
  (match sample ~marks:"" "THIS OFFER ENDS VERY SOON TODAY" with
    | [ i ] -> Text.contains i.message "capitals"
    | _ -> false)
  && sample ~marks:"" "The NASA and ESA budget" = []

let%test "degrees, numero and trademark signs are typography, not pictographs" =
  sample ~marks:""
    "Cool it to 5 \xc2\xb0C (41 \xc2\xb0F) within 2 hours. \xe2\x84\x96 4, \xc2\xa9 \
     Riverside\xe2\x84\xa2"
  = []
  && List.length (sample ~marks:"" "Fire \xe2\x9a\xa0 drill \xf0\x9f\x94\xa5") = 1

let%test "sample flags one emoji, not the marks lfm sets" =
  (match sample ~marks:"" "Great job 🎉" with
    | [ i ] -> i.message = "'🎉' is an emoji or symbol."
    | _ -> false)
  && sample ~marks:"☐❧" "☐ open ❧ © ® ™" = []
  && List.length (sample ~marks:"" "☐ open") = 1
  && List.length (sample ~marks:"" "🎉 🚀 ✨") = 1

(* Author input, stitched from the pieces Markdown and the directives are made of. *)
let fuzz_pieces =
  [|
    "# H";
    "#### Deep";
    "Text";
    "*em* **b** _u_";
    "- item";
    "  - nested";
    "      - deep";
    "1. one";
    "- [x] done";
    "> quote";
    ">";
    "";
    "";
    "---";
    "***";
    "___";
    "| a | b |";
    "|--|:-:|";
    "| 1 | 2 |";
    "```";
    "    code";
    "<div>";
    "<b>x</b>";
    "![i](a.png \"50%\")";
    "[l](u \"t\")";
    "<https://x>";
    "`c`";
    "\"q\" 'q' -- ...";
    "5 kg § 14 1. Mai";
    "==f==";
    "::: center";
    "::: columns 1 2";
    "::: columns x";
    "+++";
    ":::";
    "::: title";
    "::: form";
    "Name: ==x==";
    "::: signature";
    "::: wobble";
    "===";
    "[r]: /u";
    "[r]";
    "\\*";
    "\t- tab";
    "\r";
    "\u{FEFF}";
    "\xff\xfe";
    "[[[[a]]";
    "*a **b* c**";
    "&amp; &#x41; &#99999999; &copy";
    "  ## in item";
    "  | x |";
    "  > q";
  |]

let fuzz_gen =
  let open Fennec_hunt_prop.Gen in
  map (String.concat "\n")
    (list_size (int_range 0 30)
       (oneof
          [
            map (fun i -> fuzz_pieces.(i)) (int_range 0 (Array.length fuzz_pieces - 1));
            string_size (int_range 0 12);
          ]))

let%prop
    "parsing never raises; blocks and problems point inside the file; columns have a width each \
     [budget 400ms: 400 documents]" =
  Fennec_hunt_prop.forall ~count:400 ~print:String.escaped fuzz_gen (fun src ->
      let ls = lines src in
      let n = Array.length ls in
      let settings, start, p1 = front_matter ls in
      let bl, p2 =
        parse ~first_line:(start + 1) ~lang:"de" ~directives:docs (Array.sub ls start (n - start))
      in
      let inside l = l >= 1 && l <= n in
      let rec ok (b : block) =
        inside b.line
        &&
        match b.kind with
        | Box ch -> List.for_all ok ch
        | Columns { cols; widths } ->
            List.length cols = List.length widths
            && List.for_all (fun w -> w > 0.) widths
            && List.for_all (List.for_all ok) cols
        | _ -> true
      in
      List.for_all ok bl
      && List.for_all (fun (p : problem) -> inside p.line) (p1 @ p2)
      && List.for_all (fun (s : setting) -> s.line >= 2 && s.line < start) settings)

(* ── Slides dialect tests ── *)

let deck src = slides ~lang:"en" (lines src)

let%test "a --- splits slides even under a paragraph; each slide's line is its first block's" =
  match deck "# One\nIntro line\n---\n# Two\n\n---\n# Three" with
  | [ a; b; c ], [] ->
      kinds a.body = [ "h"; "p" ]
      && List.map (fun (s : slide) -> s.line) [ a; b; c ] = [ 1; 4; 7 ]
      && kinds b.body = [ "h" ]
      && kinds c.body = [ "h" ]
  | _ -> false

let%test "notes hold their blocks; several on a slide join in order, wherever they stand" =
  match deck "## T\n::: notes\nSay this.\n\n- and this\n:::\nBody\n::: notes\nMore\n:::" with
  | [ s ], [] -> kinds s.body = [ "h"; "p" ] && kinds s.notes = [ "p"; "list"; "p" ]
  | _ -> false

let%test "a --- inside a ::: block or a code fence never splits; inside a block it is reported" =
  (match deck "## A\n::: notes\nSay\n---\nmore\n:::\n---\n## B" with
    | [ a; _ ], [ p ] ->
        p.line = 4
        && p.message = "--- inside ::: notes starts no slide."
        && kinds a.notes = [ "p"; "p" ]
    | _ -> false)
  &&
  match deck "## A\n```\n---\n```\n---\n## B" with
  | [ _; b ], ps -> b.line = 6 && has ps "Code blocks" && not (has ps "slide")
  | _ -> false

let%test "other rules are reported, never a slide break, ornament or heading underline" =
  let src = "## A\nText\n----\n- - -\n\n***\n\n___\n\n* * *\n> ***" in
  match deck src with
  | [ s ], ps ->
      lines_of ps = [ 3; 4; 6; 8; 10; 11 ]
      && List.hd ps = { line = 3; message = "\"----\" does not start a slide."; hint = rule_hint }
      && kinds s.body = [ "h"; "p"; "box" ]
  | _ -> false

let%test "an empty part is an empty slide at its ---; notes in another block are a problem" =
  (match deck "## A\n---\n\n---\n## C" with
    | [ _; b; _ ], [] -> b.line = 2 && b.body = [] && b.notes = []
    | _ -> false)
  &&
  match deck "## A\n::: columns\nx\n+++\n::: notes\ny\n:::\n:::" with
  | [ s ], [ p ] ->
      p.line = 5 && p.message = "::: notes sits inside another ::: block." && s.notes = []
  | _ -> false

let%test "a document still reads --- as a page break and notes as unknown" =
  kinds (clean "A\n\n---\n\nB") = [ "p"; "break"; "p" ]
  && has (snd (parse_doc "::: notes\nx\n:::")) "Directive ::: notes is unknown here."

let%test "front matter comes off before the cut; problems carry file lines" =
  match read_slides ~lang:"en" "---\ntitle: T\n---\n## A\n---\n## B\n***" with
  | [ { key = "title"; _ } ], [ a; b ], [ p ] -> a.line = 4 && b.line = 6 && p.line = 7
  | _ -> false

let%prop
    "cutting slides never raises; every slide, block and problem points inside the file [budget \
     400ms: 400 decks]" =
  Fennec_hunt_prop.forall ~count:400 ~print:String.escaped fuzz_gen (fun src ->
      let src = Text.replace_all src ~sub:"::: center" ~by:"::: notes" in
      let ls = lines src in
      let n = Array.length ls in
      let _, ss, ps = read_slides ~lang:"de" src in
      let inside l = l >= 1 && l <= n in
      let rec ok (b : block) =
        inside b.line
        &&
        match b.kind with
        | Box ch -> List.for_all ok ch
        | Columns { cols; _ } -> List.for_all (List.for_all ok) cols
        | Page_break | Ornament -> false
        | _ -> true
      in
      ss <> []
      && List.for_all
           (fun (s : slide) ->
             (* A body that is empty, all front matter, starts on the line after the file. *)
             (inside s.line || s.line = n + 1) && List.for_all ok s.body && List.for_all ok s.notes)
           ss
      && List.for_all (fun (p : problem) -> inside p.line) ps)

(* ── Book profile tests ── *)

let book ?(lang = "en") src = Book.render ~lang src

let%test "book typography by language: quotes, dashes, ellipses, apostrophes" =
  let body lang s = (book ~lang ("# T\n\n" ^ s)).body in
  body "de" "Sie sagte \"Ja\" -- und ging... Das ist's."
  = "<p>Sie sagte \u{201E}Ja\u{201C} \u{2013} und ging\u{2026} Das ist\u{2019}s.</p>\n"
  && body "en" "\"Yes\" --- 'no'" = "<p>\u{201C}Yes\u{201D} \u{2014} \u{2018}no\u{2019}</p>\n"
  && body "de-AT" "\"Ja\"" = "<p>\u{201E}Ja\u{201C}</p>\n"
  && body "fr" "\"Oui\"" = "<p>\u{AB}\u{A0}Oui\u{A0}\u{BB}</p>\n"

let%test "book blocks: title, paragraphs, a scene break, a quotation, a list, a figure, footnotes" =
  let t =
    book
      "# The *Title*\n\n\
       First line\n\
       same paragraph.\n\n\
       ***\n\n\
       > A quote\n\
       > goes on.\n\n\
       - one\n\
       - two\n\n\
       ![A map](../images/map.png)\n\n\
       A note[^1] and a [link](02.md).\n\n\
       [^1]: The note.\n\
       <!-- hidden\n\
      \   comment -->"
  in
  t.title = "The Title"
  && Text.contains t.body "<p>First line same paragraph.</p>"
  && Text.contains t.body "<hr class=\"scene\"/>"
  && Text.contains t.body "<blockquote><p>A quote goes on.</p></blockquote>"
  && Text.contains t.body "<ul>\n<li>one</li>\n<li>two</li>\n</ul>"
  && Text.contains t.body "<figure><img src=\"../images/map.png\" alt=\"A map\"/></figure>"
  && Text.contains t.body "href=\"#fn-1\""
  && Text.contains t.body "id=\"fn-1\""
  && (not (Text.contains t.body "hidden"))
  && t.images = [ "../images/map.png" ]
  && t.links = [ "02.md" ]

let%test "book inline: emphasis, strong, code, escapes; an underscore inside a word stays" =
  let t = book "# T\n\n*a* **b** _c_ `x<y` snake_case_name \\*not\\* & <b>" in
  Text.contains t.body
    "<em>a</em> <strong>b</strong> <em>c</em> <code>x&lt;y</code> snake_case_name *not* &amp; \
     &lt;b&gt;"

let%test
    "book footnotes are numbered by first reference, whatever their labels, and lead their notes" =
  let t = book "# T\n\nOne[^b] and two[^a], one again[^b].\n\n[^a]: Note a.\n[^b]: Note b.\n" in
  let at s = Option.value (Text.find t.body s) ~default:(-1) in
  Text.contains t.body "href=\"#fn-b\" id=\"fnref-b\">1</a>"
  && Text.contains t.body "href=\"#fn-a\" id=\"fnref-a\">2</a>"
  && Text.contains t.body "href=\"#fn-b\">1</a>"
  && at "<a href=\"#fnref-b\">1</a>. Note b." < at "<a href=\"#fnref-a\">2</a>. Note a."
  && at "<a href=\"#fnref-b\">1</a>. Note b." > 0
  && t.ids = [ "fnref-a"; "fnref-b"; "fn-a"; "fn-b" ]

let%test "book: --- under a paragraph is a scene break, an indented line prose, HTML text" =
  (book "# T\n\nEnd of scene.\n---\n    Indented on.\n\n<div>x</div>").body
  = "<p>End of scene.</p>\n\
     <hr class=\"scene\"/>\n\
     <p>Indented on.</p>\n\
     <p>&lt;div&gt;x&lt;/div&gt;</p>\n"

let%test "book: a quote after a dash opens, a decade's apostrophe closes, none stays straight" =
  (book "# T\n\nsay:--\"This\" in the '90s, \u{201E}Ja\", sagte sie!\"[^1]").body
  = "<p>say:\u{2013}\u{201C}This\u{201D} in the \u{2019}90s, \u{201E}Ja\u{201D}, sagte \
     sie!\u{201D}<sup><a epub:type=\"noteref\" href=\"#fn-1\" id=\"fnref-1\">1</a></sup></p>\n"

(* Whether XHTML is well formed as far as the reader cares: every element closed in order, no
   stray angle bracket, every ampersand a reference. *)
let%fixture well_formed x =
  let n = String.length x in
  let rec go i stack =
    if i >= n then stack = []
    else
      match x.[i] with
      | '<' -> (
          match String.index_from_opt x i '>' with
          | None -> false
          | Some e ->
              let tag = String.sub x (i + 1) (e - i - 1) in
              let name t =
                match String.index_opt t ' ' with Some k -> String.sub t 0 k | None -> t
              in
              if tag = "" || String.contains tag '<' then false
              else if tag.[0] = '/' then
                match stack with
                | top :: rest when top = String.sub tag 1 (String.length tag - 1) -> go (e + 1) rest
                | _ -> false
              else if tag.[String.length tag - 1] = '/' then go (e + 1) stack
              else go (e + 1) (name tag :: stack))
      | '>' -> false
      | '&' -> List.exists (Text.at x i) [ "&amp;"; "&lt;"; "&gt;"; "&quot;" ] && go (i + 1) stack
      | _ -> go (i + 1) stack
  in
  go 0 []

let book_pieces =
  [|
    "# ";
    "## ";
    "> ";
    "- ";
    "1. ";
    "***";
    "* * *";
    "---";
    "___";
    "*";
    "**";
    "_";
    "`";
    "```";
    "\\";
    "[";
    "]";
    "](";
    ")";
    "![a";
    "[^1]";
    "![^1]";
    "[^1]: ";
    "[r]: /u";
    "<!--";
    "-->";
    "<b>";
    "<https://x>";
    "&";
    "&amp;";
    "\"";
    "'";
    "--";
    "...";
    "\n";
    "\n\n";
    "    ";
    "\t";
    "\r\n";
    "word";
    " ";
    "\xc3\xa9";
    "\xe2\x80";
    "\xef\xbb\xbf";
  |]

let%prop
    "the book profile never raises, renders well-formed XHTML in any language, and every block \
     points inside the file [budget 300ms: 300 generated texts, three languages]" =
  let gen =
    let open Fennec_hunt_prop.Gen in
    map (String.concat "")
      (list_size (int_range 0 60)
         (oneof
            [
              map (fun i -> book_pieces.(i)) (int_range 0 (Array.length book_pieces - 1));
              string_size (int_range 0 8);
            ]))
  in
  Fennec_hunt_prop.forall ~count:300 ~print:String.escaped gen (fun s ->
      let ls = lines (Book.uncommented s) in
      let n = Array.length ls in
      let inside l = l >= 1 && l <= n in
      let rec ok nd =
        inside nd.bline
        && List.for_all (fun (_, l) -> inside l) nd.blines
        && List.for_all ok nd.kids
      in
      ok (parse_chunk ~book:true ls 1 (Hashtbl.create 1))
      && List.for_all
           (fun lang ->
             let t = Book.render ~lang s in
             well_formed t.body && not (String.contains t.title '\n'))
           [ "en"; "de"; "fr" ])

(* ── Paper profile tests ── *)

let paper = Paper.read ~lang:"en"

let%fixture paper_sample =
  {|---
title: Sleep and Exams
authors:
  - name: Ann Smith
    affiliation: Somewhere University
    corresponding: true
  - name: Bo Ng
keywords: [sleep, exams]
abstract: |
  First line.
  Second line.
---

# Introduction {#sec:intro}

Sleep matters [@walker2017; see @smith2020deep, p. 12] and @lecun2015deep
agrees, as @fig:scores and [@tbl:means] show; $E = mc^2$ holds.[^1]

$$
\bar{x} = \frac{1}{n}\sum_i x_i
$$ {#eq:mean}

![Scores by *night*.](images/scores.png){#fig:scores width=80%}

```chart
type: bar
data: data/scores.csv
```
: Mean score by hours slept. {#fig:bars}

| Group | Mean |
|-------|-----:|
| A     | 3.1  |
: Means by group. {#tbl:means}

# Acknowledgments {-}

Thanks.

[^1]: A note with $x$.
|}

let%test
    "the paper profile: front matter lists and maps, sections, citations, references, math, \
     figures, charts, tables and notes, each at its line" =
  let t = paper paper_sample in
  let open Paper in
  let kinds =
    List.map
      (fun (b : block) ->
        ( b.line,
          match b.kind with
          | Heading { level; id; numbered; _ } ->
              Printf.sprintf "h%d %s %b" level (Option.value ~default:"" id) numbered
          | Para _ -> "p"
          | Equation { tex; id } -> "eq " ^ Option.value ~default:"" id ^ " " ^ tex
          | Figure { src; id; pairs; caption } ->
              Printf.sprintf "fig %s %s %s %s" src (Option.value ~default:"" id)
                (String.concat "," (List.map (fun (k, v) -> k ^ "=" ^ v) pairs))
                (plain caption)
          | Chart { spec_line; id; caption; spec } ->
              Printf.sprintf "chart %d %s %s %s" spec_line (Option.value ~default:"" id)
                (plain caption) spec
          | Table { caption; id; table } ->
              Printf.sprintf "tbl %s %s %d" (Option.value ~default:"" id) (plain caption)
                (List.length table.rows)
          | Footnote { label; text } -> "note " ^ label ^ " " ^ plain text
          | _ -> "other" ))
      t.blocks
  in
  let inl = ref [] in
  iter_inlines
    (function
      | Cite { items; narrative; line } ->
          inl :=
            Printf.sprintf "%d cite%s %s" line
              (if narrative then "!" else "")
              (String.concat ";"
                 (List.map (fun c -> c.prefix ^ "@" ^ c.key ^ "," ^ c.locator) items))
            :: !inl
      | Ref { refs; line } ->
          inl := Printf.sprintf "%d ref %s" line (String.concat ";" (List.map snd refs)) :: !inl
      | Math { tex; line; _ } -> inl := Printf.sprintf "%d math %s" line tex :: !inl
      | Note { label; line } -> inl := Printf.sprintf "%d note %s" line label :: !inl
      | _ -> ())
    t.blocks;
  let authors =
    match field "authors" t.front with
    | Some { value = Items [ Fields (a, 4); Fields (b, 7) ]; _ } ->
        List.map (fun (f : field) -> (f.key, text f.value, f.line)) (a @ b)
    | _ -> []
  in
  t.problems = []
  && authors
     = [
         ("name", "Ann Smith", 4);
         ("affiliation", "Somewhere University", 5);
         ("corresponding", "true", 6);
         ("name", "Bo Ng", 7);
       ]
  && (match field "keywords" t.front with
    | Some { value = Items [ Plain ("sleep", _); Plain ("exams", _) ]; _ } -> true
    | _ -> false)
  && Option.map (fun (f : field) -> text f.value) (field "abstract" t.front)
     = Some "First line.\nSecond line."
  && kinds
     = [
         (14, "h1 sec:intro true");
         (16, "p");
         (19, "eq eq:mean \\bar{x} = \\frac{1}{n}\\sum_i x_i");
         (23, "fig images/scores.png fig:scores width=80% Scores by night.");
         (25, "chart 26 fig:bars Mean score by hours slept. type: bar\ndata: data/scores.csv");
         (31, "tbl tbl:means Means by group. 1");
         (36, "h1  false");
         (38, "p");
         (40, "note 1 A note with x.");
       ]
  && List.rev !inl
     = [
         "16 cite @walker2017,;see@smith2020deep,p. 12";
         "16 cite! @lecun2015deep,";
         "17 ref fig:scores";
         "17 ref tbl:means";
         "17 math E = mc^2";
         "17 note 1";
         "40 math x";
       ]

let%test "the paper profile reports what it cannot read, at its lines" =
  let t =
    paper
      "# A\n\n\
       #### Deep\n\n\
       # B {#intro}\n\n\
       Text[^x] and [@a; @fig:b] ![i](x.png) here.\n\n\
       : Lost caption.\n\n\
       ---\n\n\
       $$ x\n\n\
       after\n\n\
       [^y]: Unused.\n"
  in
  List.map (fun (p : problem) -> (p.line, p.message)) t.problems
  = [
      (3, "Heading level 4 is too deep.");
      (5, "Section label \"intro\" does not start with sec:.");
      (7, "A bracket mixes citations and cross-references.");
      (7, "An image stands inside a paragraph.");
      (7, "Footnote [^x] has no definition.");
      (9, "A caption line stands under no table.");
      (11, "A rule does not belong in a paper.");
      (13, "A display formula has no closing $$.");
      (17, "Footnote [^y] is never referred to.");
    ]

let%test "no citation where Markdown or prose means something else: emails, prices, code, links" =
  let t =
    paper
      "Mail ann@example.org, pay $5 and $10, run `@x $y$`, see [site](https://x.org/@me) or \
       <https://x.org/@a>, and \\$1 or \\@b."
  in
  let found = ref 0 in
  Paper.iter_inlines
    (function Paper.Cite _ | Paper.Ref _ | Paper.Math _ | Paper.Note _ -> incr found | _ -> ())
    t.blocks;
  !found = 0 && t.problems = []
  &&
  match t.blocks with
  | [ { kind = Paper.Para l; _ } ] ->
      Text.replace_all (Paper.plain l) ~sub:nbsp ~by:" "
      = "Mail ann@example.org, pay $5 and $10, run @x $y$, see site or https://x.org/@a, and $1 or \
         @b."
  | _ -> false

let%test "the office, slides and book profiles read a paper's syntax as before" =
  let src = "Text [@a] and $x$ {#eq:x}\n\n$$ y $$" in
  (match parse_doc src with
    | [ { kind = Para r; _ }; { kind = Para r2; _ } ], [] ->
        plain r = "Text [@a] and $x$ {#eq:x}" && plain r2 = "$$ y $$"
    | _ -> false)
  && (book ("# T\n\n" ^ src)).body = "<p>Text [@a] and $x$ {#eq:x}</p>\n<p>$$ y $$</p>\n"

let paper_pieces =
  [|
    "---\n";
    "title: T\n";
    "authors:\n";
    "  - name: A\n";
    "    affiliation: B\n";
    "  - C\n";
    "keywords: [a, b]\n";
    "abstract: >\n";
    "  x\n";
    "# ";
    "## ";
    "#### ";
    "{#sec:a}";
    "{-}";
    "{#fig:x w=1}";
    "{";
    "}";
    "[@a]";
    "[@a, p. 1]";
    "[@a; @b]";
    "[see -@a]";
    "@a";
    "@fig:x";
    "@eq:";
    "[@tbl:x]";
    "$";
    "$$";
    "$x$";
    "$$\n";
    "\\$";
    "[^1]";
    "[^1]: n\n";
    "![c](i.png)";
    "```chart\n";
    "```\n";
    ": cap {#tbl:t}\n";
    "| a | b |\n";
    "|---|---|\n";
    "| 1 | 2 |\n";
    "- ";
    "> ";
    "1. ";
    "*";
    "**";
    "`";
    "<";
    ">";
    "](";
    ")";
    "[";
    "]";
    "\n";
    "\n\n";
    " ";
    "word";
    "\xc3\xa9";
    "\xef\xb7\x90";
    "\xee\x80\x80";
    "\xff";
    "\r\n";
  |]

let%prop
    "the paper profile never raises; every block, inline and problem points inside the file \
     [budget 400ms: 300 generated papers]" =
  let gen =
    let open Fennec_hunt_prop.Gen in
    map (String.concat "")
      (list_size (int_range 0 60)
         (oneof
            [
              map (fun i -> paper_pieces.(i)) (int_range 0 (Array.length paper_pieces - 1));
              string_size (int_range 0 8);
            ]))
  in
  Fennec_hunt_prop.forall ~count:300 ~print:String.escaped gen (fun s ->
      let t = paper s in
      let n = Array.length (lines s) in
      let inside l = l >= 1 && l <= n in
      let ok = ref true in
      Paper.walk (fun (b : Paper.block) -> if not (inside b.line) then ok := false) t.blocks;
      Paper.iter_inlines
        (function
          | Paper.Cite { line; _ }
          | Paper.Ref { line; _ }
          | Paper.Math { line; _ }
          | Paper.Note { line; _ } ->
              if not (inside line) then ok := false
          | Paper.Text x -> if Text.contains x "\u{FDD0}" then ok := false
          | _ -> ())
        t.blocks;
      let rec fields (fs : Paper.field list) =
        List.for_all
          (fun (f : Paper.field) ->
            inside f.line
            &&
            match f.value with
            | Paper.Scalar _ -> true
            | Paper.Items is ->
                List.for_all
                  (function
                    | Paper.Plain (_, l) -> inside l | Paper.Fields (fs, l) -> inside l && fields fs)
                  is)
          fs
      in
      !ok && fields t.front && List.for_all (fun (p : problem) -> inside p.line) t.problems)

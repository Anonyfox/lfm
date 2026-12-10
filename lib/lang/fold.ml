(* Text and patterns folded to ASCII, so pattern sets compile without Unicode classes (section 13):
   Unicode letter, word and negated classes cost the regex engine most of its compile time, and
   bounded repeats of them multiply it.

   Folding is exact, not approximate:
   - Text is lowercased (Lfm_base.Utf8.lowercase), so a pattern names no capital letter: folded
     text has none of its own. ASCII bytes then stay.
   - A non-ASCII letter becomes a token of three capitals, the first from A-H, the others from I-Z.
     Letters are lfm's word characters (Lfm_base.Utf8.word), as everywhere else in lfm: they keep an
     accent mark in its word, where Unicode's \p{L} would split it, and leave out variation selectors.
     Only a token's first byte comes from A-H, so a match never starts or ends inside one; tokens
     are word characters, so \b and \w see letters where letters were.
   - A non-ASCII space becomes a space; each punctuation mark lfm's patterns name becomes its own
     control byte; the pictographs of copy.emoji share one; any other symbol shares another.
   - Patterns are rewritten to match: a letter is its token; \w, \p{L} and . accept a whole token as
     one character, so a bounded repeat still counts characters. A construct that cannot be
     rewritten exactly is refused, never approximated.
   Offsets map back to the original text, byte for byte. *)

(* ── Letters ── *)

(* The letters with tokens of their own, in this order; any other letter shares the last token. *)
let letter_ranges = [ (0xC0, 0x24F); (0x370, 0x3FF); (0x400, 0x4FF); (0x1E00, 0x1EFF) ]

let index cp =
  let rec go base = function
    | [] -> None
    | (a, b) :: rest ->
        if cp >= a && cp <= b then Some (base + cp - a) else go (base + b - a + 1) rest
  in
  go 0 letter_ranges

let tokens = 8 * 18 * 18

let token_of_index i =
  let i = min i (tokens - 1) in
  let b = Bytes.create 3 in
  Bytes.set b 0 (Char.chr (Char.code 'A' + (i / 324)));
  Bytes.set b 1 (Char.chr (Char.code 'I' + (i / 18 mod 18)));
  Bytes.set b 2 (Char.chr (Char.code 'I' + (i mod 18)));
  Bytes.to_string b

let letter_token cp = token_of_index (match index cp with Some i -> i | None -> tokens - 1)

(* ── Marks and symbols ── *)

(* Each to its own control byte, none of them white space (tab to return are kept free). *)
let marks =
  [ (0x2014, '\x01'); (0x2013, '\x02'); (0x2026, '\x03'); (0x2018, '\x04'); (0x2019, '\x05');
    (0x201C, '\x06'); (0x201D, '\x07'); (0x201E, '\x08'); (0x201A, '\x0E'); (0xAB, '\x0F');
    (0xBB, '\x10'); (0x2039, '\x11'); (0x203A, '\x12'); (0xB7, '\x13'); (0x2022, '\x14');
    (0x20AC, '\x15'); (0xA3, '\x16'); (0xA9, '\x17'); (0xAE, '\x18'); (0x2122, '\x19');
    (0xB0, '\x1A'); (0x2010, '\x1B'); (0x2011, '\x1C'); (0xBF, '\x1E'); (0xA1, '\x00') ]
[@@ocamlformat "disable"]

(* copy.emoji's pictographs, exactly. *)
let pictograph cp =
  (cp >= 0x1F300 && cp <= 0x1FAFF) || (cp >= 0x2600 && cp <= 0x26FF) || cp = 0x2705 || cp = 0x2728

let pictograph_byte = '\x1D'
let other_symbol = '\x1F'

(* What a lowercase code point folds to. *)
let fold_lower cp =
  if cp < 0x80 then String.make 1 (Char.chr cp)
  else if Lfm_base.Utf8.is_white cp then " "
  else
    match List.assoc_opt cp marks with
    | Some c -> String.make 1 c
    | None ->
        if pictograph cp then String.make 1 pictograph_byte
        else if Lfm_base.Utf8.word cp then letter_token cp
        else String.make 1 other_symbol

let fold_cp cp = fold_lower (Lfm_base.Utf8.lower_cp cp)

(* A capital letter, which folded text never holds. *)
let capital cp = Lfm_base.Utf8.lower_cp cp <> cp

(* ── Text ── *)

type text = {
  ascii : string;
  source : int array;
      (** For each byte of [ascii] and its end, the byte offset in the original; empty when they are
          the same (text all ASCII). *)
}

let text s =
  let n = String.length s in
  if String.for_all (fun c -> Char.code c < 0x80) s then
    { ascii = String.lowercase_ascii s; source = [||] }
  else
    (* A code point folds to at most half again its bytes: a two-byte letter to a three-byte token.
       A byte that is not UTF-8 is one symbol, never the three-byte token U+FFFD's letter would be. *)
    let out = Bytes.create ((2 * n) + 1) and src = Array.make ((2 * n) + 2) 0 in
    let k = ref 0 and i = ref 0 in
    while !i < n do
      let d = String.get_utf_8_uchar s !i in
      String.iter
        (fun c ->
          Bytes.set out !k c;
          src.(!k) <- !i;
          incr k)
        (if Uchar.utf_decode_is_valid d then fold_cp (Uchar.to_int (Uchar.utf_decode_uchar d))
         else String.make 1 other_symbol);
      i := !i + Uchar.utf_decode_length d
    done;
    src.(!k) <- n;
    { ascii = Bytes.sub_string out 0 !k; source = Array.sub src 0 (!k + 1) }

let span t (a, b) = if t.source = [||] then (a, b) else (t.source.(a), t.source.(b))

(* ── Patterns ── *)

exception Refused of string

let token_class = "[A-H][I-Z][I-Z]"
let letter = "(?:[a-z]|" ^ token_class ^ ")"
let word_char = "(?:[a-z0-9_]|" ^ token_class ^ ")"

(* Capitals occur only in tokens, so a class that may match anything else leaves all of them out. *)
let any_char = "(?:[^\\nA-Z]|" ^ token_class ^ ")"
let non_space = "(?:[^\\sA-Z]|" ^ token_class ^ ")"
let non_digit = "(?:[^0-9A-Z]|" ^ token_class ^ ")"
let byte c = Printf.sprintf "\\x%02X" (Char.code c)
let alnum = function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> true | _ -> false

(* A non-ASCII code point as a pattern unit. *)
let unit_of cp =
  if capital cp then raise (Refused (Printf.sprintf "the capital U+%04X: folded text has none" cp));
  match fold_cp cp with
  | " " -> " "
  | f when String.length f = 3 ->
      if index cp = None then
        raise (Refused (Printf.sprintf "the letter U+%04X has no token of its own" cp))
      else "(?:" ^ f ^ ")"
  | f when f.[0] = pictograph_byte || f.[0] = other_symbol ->
      raise (Refused (Printf.sprintf "U+%04X stands for a group of symbols" cp))
  | f -> byte f.[0]

let ascii_unit cp =
  if cp >= 0x41 && cp <= 0x5A then raise (Refused "a capital letter: folded text has none")
  else byte (Char.chr cp)

(* One class, [s] from just after its "[": its rewritten form and where it ends. *)
let cls s start =
  let n = String.length s in
  let negated = start < n && s.[start] = '^' in
  let i = ref (if negated then start + 1 else start) in
  let ascii = Buffer.create 16 and alts = ref [] and letters = ref false and picto = ref [] in
  let first = ref true in
  let cp_at = Lfm_base.Utf8.decode s in
  let item j =
    (* One element: its code point (or -1 for a class escape handled here) and its end. *)
    if s.[j] = '\\' then
      if j + 1 >= n then raise (Refused "a trailing backslash")
      else
        match s.[j + 1] with
        | 'w' ->
            letters := true;
            Buffer.add_string ascii "a-z0-9_";
            (-1, j + 2)
        | 'd' ->
            Buffer.add_string ascii "0-9";
            (-1, j + 2)
        | 's' ->
            Buffer.add_string ascii "\\s";
            (-1, j + 2)
        | 'p' when j + 4 < n && String.sub s (j + 2) 3 = "{L}" ->
            letters := true;
            Buffer.add_string ascii "a-z";
            (-1, j + 5)
        | 'x' when j + 2 < n && s.[j + 2] = '{' ->
            let e = String.index_from s j '}' in
            (int_of_string ("0x" ^ String.sub s (j + 3) (e - j - 3)), e + 1)
        | 'x' when j + 3 < n -> (int_of_string ("0x" ^ String.sub s (j + 2) 2), j + 4)
        | 'W' | 'D' | 'S' | 'P' -> raise (Refused "a negated class escape inside a class")
        | 'n' -> (10, j + 2)
        | 't' -> (9, j + 2)
        | 'r' -> (13, j + 2)
        | 'f' -> (12, j + 2)
        | 'v' -> (11, j + 2)
        | c when alnum c -> raise (Refused (Printf.sprintf "the escape \\%c inside a class" c))
        | c -> (Char.code c, j + 2)
    else
      let cp, len = cp_at j in
      (cp, j + len)
  in
  let add_cp cp =
    if cp < 0x80 then
      let c = Char.chr cp in
      if c >= 'A' && c <= 'Z' then raise (Refused "a capital letter: folded text has none")
      else if alnum c then Buffer.add_char ascii c
      else Buffer.add_string ascii (byte c)
    else if Lfm_base.Utf8.is_white cp then Buffer.add_char ascii ' '
    else if capital cp then
      raise (Refused (Printf.sprintf "the capital U+%04X: folded text has none" cp))
    else
      match fold_cp cp with
      | f when String.length f = 3 ->
          if index cp = None then
            raise (Refused (Printf.sprintf "the letter U+%04X has no token of its own" cp));
          alts := f :: !alts
      | f when f.[0] = pictograph_byte -> picto := cp :: !picto
      | f when f.[0] = other_symbol ->
          raise (Refused (Printf.sprintf "U+%04X stands for a group of symbols" cp))
      | f -> Buffer.add_string ascii (byte f.[0])
  in
  let closed = ref false in
  while not !closed do
    if !i >= n then raise (Refused "an unclosed class");
    if s.[!i] = ']' && not !first then (
      closed := true;
      incr i)
    else begin
      first := false;
      let a, j = item !i in
      if a >= 0 && j < n - 1 && s.[j] = '-' && s.[j + 1] <> ']' then begin
        let b, k = item (j + 1) in
        if b < 0 then raise (Refused "a range ending in a class escape");
        if a < 0x80 && b < 0x80 then begin
          if a <= Char.code 'Z' && b >= Char.code 'A' then
            raise (Refused "a range across the capitals");
          add_cp a;
          Buffer.add_char ascii '-';
          add_cp b
        end
        else if pictograph a && pictograph b then picto := a :: b :: !picto
        else raise (Refused "a range of non-ASCII characters other than pictographs");
        i := k
      end
      else begin
        if a >= 0 then add_cp a;
        i := j
      end
    end
  done;
  if !picto <> [] then Buffer.add_string ascii (byte pictograph_byte);
  let out =
    if negated then begin
      if !alts <> [] then raise (Refused "a negated class that names letters");
      (* Letters stay outside a negated class unless it names \w; a token is one character. *)
      if !letters then "[^" ^ Buffer.contents ascii ^ "A-Z]"
      else "(?:[^" ^ Buffer.contents ascii ^ "A-Z]|" ^ token_class ^ ")"
    end
    else
      let parts =
        (if Buffer.length ascii > 0 then [ "[" ^ Buffer.contents ascii ^ "]" ] else [])
        @ List.rev !alts
        @ if !letters then [ token_class ] else []
      in
      match parts with
      | [] -> raise (Refused "an empty class")
      | _ -> "(?:" ^ String.concat "|" parts ^ ")"
  in
  (out, !i)

let pattern p =
  let n = String.length p in
  let b = Buffer.create (n * 2) in
  let i = ref 0 in
  while !i < n do
    match p.[!i] with
    | '\\' when !i + 1 < n -> (
        match p.[!i + 1] with
        | 'w' ->
            Buffer.add_string b word_char;
            i := !i + 2
        | 'W' ->
            Buffer.add_string b "[^a-zA-Z0-9_]";
            i := !i + 2
        | 'S' ->
            Buffer.add_string b non_space;
            i := !i + 2
        | 'D' ->
            Buffer.add_string b non_digit;
            i := !i + 2
        | 'p' when !i + 4 < n && String.sub p (!i + 2) 3 = "{L}" ->
            Buffer.add_string b letter;
            i := !i + 5
        | 'p' | 'P' -> raise (Refused "a Unicode property other than \\p{L}")
        | 'x' when !i + 2 < n && p.[!i + 2] = '{' ->
            let e = String.index_from p !i '}' in
            let cp = int_of_string ("0x" ^ String.sub p (!i + 3) (e - !i - 3)) in
            Buffer.add_string b (if cp < 0x80 then ascii_unit cp else unit_of cp);
            i := e + 1
        | 'x' when !i + 3 < n ->
            Buffer.add_string b (ascii_unit (int_of_string ("0x" ^ String.sub p (!i + 2) 2)));
            i := !i + 4
        | 'b' when !i + 2 < n && p.[!i + 2] = '{' ->
            (* \b{start-half} and its kin: ASCII word characters are what tokens are made of. *)
            let e = String.index_from p !i '}' in
            Buffer.add_string b (String.sub p !i (e - !i + 1));
            i := e + 1
        | _ ->
            Buffer.add_string b (String.sub p !i 2);
            i := !i + 2)
    | '[' ->
        let c, j = cls p (!i + 1) in
        Buffer.add_string b c;
        i := j
    | '.' ->
        Buffer.add_string b any_char;
        incr i
    | '(' when !i + 2 < n && p.[!i + 1] = '?' && p.[!i + 2] <> ':' ->
        raise (Refused "flags or look-around in a group")
    | 'A' .. 'Z' -> raise (Refused "a capital letter: folded text has none")
    | c when Char.code c < 0x80 ->
        Buffer.add_char b c;
        incr i
    | _ ->
        let d = String.get_utf_8_uchar p !i in
        Buffer.add_string b (unit_of (Uchar.to_int (Uchar.utf_decode_uchar d)));
        i := !i + Uchar.utf_decode_length d
  done;
  Buffer.contents b

(* ── Scanning ── *)

type patterns = (string, string) result list

let patterns ps =
  List.map
    (fun p -> try Ok (pattern p) with Refused why -> Error ("not foldable to ASCII: " ^ why))
    ps

(* Folding is pure: two domains that both fold store the same patterns. *)
let once ps =
  let cell = Atomic.make None in
  fun () ->
    match Atomic.get cell with
    | Some f -> f
    | None ->
        let f = patterns ps in
        Atomic.set cell (Some f);
        f

let refused ps = List.filter_map (function Error why -> Some why | Ok _ -> None) ps

(* As [Lfm_native.Regex.scan] with Unicode classes, offsets in the texts as given: the patterns run
   folded, in ASCII mode, on the texts folded. A pattern that does not fold says why, as one that
   does not compile does. *)
let scan (ps : patterns) texts =
  let folded = List.map text texts in
  let ok = List.filter_map Result.to_option ps in
  match Lfm_native.Regex.scan ~ascii:true ok (List.map (fun t -> t.ascii) folded) with
  | Error e -> Error e
  | Ok found ->
      let folded = Array.of_list folded in
      let k = ref 0 in
      Ok
        (Array.of_list
           (List.map
              (function
                | Error why -> Error why
                | Ok _ ->
                    let r = found.(!k) in
                    incr k;
                    Result.map (Array.mapi (fun j ms -> List.map (span folded.(j)) ms)) r)
              ps))

(* ── Tests ── *)

let%fixture unicode ps texts =
  match Lfm_native.Regex.scan ps texts with
  | Ok r -> Array.to_list (Array.map (function Ok m -> Some m | Error _ -> None) r)
  | Error _ -> []

let%fixture folded ps texts =
  match scan (patterns ps) texts with
  | Ok r -> Array.to_list (Array.map (function Ok m -> Some m | Error _ -> None) r)
  | Error _ -> []

let%fixture texts =
  [
    "naïve café — straße… „zitat“ ‘quote’ «guillemets» 🚀 ✅ x² 1 000";
    "ελληνικά και русский текст; ğüşiöç łódź; tiếng việt";
    "a  b\xc2\xa0c\xe2\x80\x89d e‑f";
    "日本語のテキスト and emoji 😀 end.";
  ]

let%test "folded matching finds what Unicode matching finds, at the same offsets" =
  let ps =
    [
      {|\p{L}+|};
      {|\w+|};
      {|\bcaf\p{L}\b|};
      {|.{3}|};
      {|[^\s]{2,4}|};
      {|\S+|};
      {|\W+|};
      {|[—–]|};
      {|[„“”‘’«»]|};
      {|[\x{1F300}-\x{1FAFF}\x{2600}-\x{26FF}\x{2705}\x{2728}]|};
      {|straße|};
      {|[äöüß]\p{L}|};
      {|\b\p{L}{4}\b|};
      {|[^a-z\s]+|};
      {|[^\w\s]|};
      {|\s+|};
      {|\d+|};
      {|\b(?:і|и)\b|};
      {|…|};
      {|ł\p{L}+|};
    ]
  in
  let u = unicode ps texts and f = folded ps texts in
  List.length u = List.length ps && u = f

let%test "what cannot fold exactly is refused, never approximated" =
  List.for_all
    (fun p -> match pattern p with exception Refused _ -> true | _ -> false)
    [
      {|\p{Lu}|};
      {|(?i)x|};
      {|[^é]|};
      {|[\W]|};
      {|[α-ω]|};
      {|X|};
      {|[A-z]|};
      {|→x|};
      {|日|};
      {|Ä|};
      {|[ÄÖ]|};
      {|\x41|};
      {|[\x{41}]|};
    ]

let%test "letters are lfm's: an accent mark stays in its word, a variation selector is a symbol" =
  folded [ {|\p{L}+|} ] [ "cafe\xcc\x81 \xe2\x9d\xa4\xef\xb8\x8f" ] = [ Some [| [ (0, 6) ] |] ]
  && unicode [ {|\p{L}+|} ] [ "cafe\xcc\x81 \xe2\x9d\xa4\xef\xb8\x8f" ] = [ Some [| [ (0, 4) ] |] ]

let%prop
    "any bytes fold, and every folded offset maps back inside the text [budget 300ms: 500 texts]" =
  Fennec_hunt_prop.forall ~count:500
    Fennec_hunt_prop.Gen.(string_size ~gen:char (int_range 0 64))
    (fun s ->
      let t = text s in
      let n = String.length t.ascii and m = String.length s in
      let a, b = span t (0, n) in
      a = 0 && b = m)

let%test "a byte that is not UTF-8 is one symbol, however many there are" =
  (text "\xc4\xd6\xdc\xc4\xd6\xdc").ascii = String.make 6 other_symbol

let%test "offsets map back byte for byte" =
  let t = text "é—a" in
  t.ascii = token_of_index (Option.get (index 0xE9)) ^ "\x01a"
  && span t (0, 3) = (0, 2)
  && span t (3, 4) = (2, 5)
  && span t (4, 5) = (5, 6)
  && (text "ÄB").ascii = (text "äb").ascii

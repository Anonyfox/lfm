open Lfm_base

(* ── Words ── *)

let apostrophe c = c = 0x27 || c = 0x2019

let fold_words f init s =
  let n = String.length s in
  let rec go acc start i =
    if i >= n then if start >= 0 then f acc start n else acc
    else
      let c, l = Utf8.decode s i in
      let w =
        Utf8.word c
        || (apostrophe c && start >= 0 && i + l < n && Utf8.word (fst (Utf8.decode s (i + l))))
      in
      if w then go acc (if start < 0 then i else start) (i + l)
      else if start >= 0 then go (f acc start i) (-1) (i + l)
      else go acc (-1) (i + l)
  in
  go init (-1) 0

let words s = List.rev (fold_words (fun acc a b -> String.sub s a (b - a) :: acc) [] s)
let word_count s = fold_words (fun acc _ _ -> acc + 1) 0 s

(* ── Sentences ── *)

let ender c = c = 0x2e || c = 0x21 || c = 0x3f || c = 0x2026

(* Closing quotes and brackets after a sentence's end: straight and curly double quotes, ’ » ) ],
   and the German “ ‘ ›. *)
let closer c =
  c = 0x22 || c = 0x29 || c = 0x5d || c = 0xbb || c = 0x201d || c = 0x2019 || c = 0x201c
  || c = 0x2018 || c = 0x203a

let space c = c = 0x20 || c = 0x09 || c = 0x0d || c = 0xa0 || c = 0x2009 || c = 0x202f || c = 0x200a

(* Abbreviations that end in a full stop and never end a sentence, lowercased, without the stop.
   Every language's list applies to every text: they do not collide. Words that also end sentences
   ("etc.", "Inc.", "dies.", "lit.") are left out: a missed break costs less than a false one. *)
let always =
  [
    "e.g";
    "i.e";
    "vs";
    "cf";
    "approx";
    "ca";
    "dr";
    "prof";
    "mr";
    "mrs";
    "ms";
    "jr";
    "dept";
    "z.b";
    "d.h";
    "u.a";
    "bzw";
    "ggf";
    "evtl";
    "inkl";
    "zzgl";
    "exkl";
    "vgl";
    "sog";
    "bspw";
    "abb";
    "jh";
    "mio";
    "mrd";
    "geb";
    "gest";
    "frl";
    "mme";
    "mlle";
    "sra";
    "dott";
    "hrsg";
    "ebd";
    "o.ä";
    "u.ä";
    "m.e";
    "o.g";
    "s.o";
    "s.u";
    "u.u";
    "z.t";
    "v.a";
    "zb";
    "dh";
    "sig";
    "núm";
  ]

(* Abbreviations before a number only: "No. 5", "S. 12", "Abs. 2". *)
let before_number =
  [ "no"; "nr"; "vol"; "fig"; "p"; "pp"; "s"; "art"; "abs"; "ziff"; "bd"; "tel"; "kap"; "pág"; "n" ]

let table l =
  let t = Hashtbl.create 64 in
  List.iter (fun a -> Hashtbl.replace t a ()) l;
  t

let abbreviations = table always
let numbered = table before_number

let months_de =
  [
    "januar";
    "jänner";
    "februar";
    "feber";
    "märz";
    "april";
    "mai";
    "juni";
    "juli";
    "august";
    "september";
    "oktober";
    "november";
    "dezember";
  ]

let cp s i = fst (Utf8.decode s i)

(* The token before byte [stop] (a full stop): back to white space or an opening mark, lowercased,
   with inner stops kept ("z.B" for "z.B."). *)
let token_before s stop =
  let rec back i =
    if i <= 0 then 0
    else
      let p = Utf8.prev s i in
      let c = cp s p in
      if Utf8.word c || c = 0x2e then back p else i
  in
  let a = back stop in
  Utf8.lowercase (String.sub s a (stop - a))

(* The word starting at byte [i], lowercased, and its first code point. *)
let word_at s i =
  let n = String.length s in
  let rec fwd j = if j < n && Utf8.word (cp s j) then fwd (j + snd (Utf8.decode s j)) else j in
  let e = fwd i in
  (Utf8.lowercase (String.sub s i (e - i)), if i < n then cp s i else 0)

let encode c =
  let b = Buffer.create 4 in
  Buffer.add_utf_8_uchar b (Uchar.of_int c);
  Buffer.contents b

(* A lowercase letter: one whose uppercase differs, so caseless scripts never count. *)
let is_lower c =
  Utf8.word c
  && Utf8.lower_cp c = c
  &&
  let e = encode c in
  Utf8.uppercase e <> e

let all_digits t = t <> "" && String.for_all (fun c -> c >= '0' && c <= '9') t

(* Whether a run of enders at [a, b), followed by white space and then byte [next], ends no
   sentence. Only a single full stop can be an abbreviation's; ? ! and … end a sentence unless the
   next word is lowercase. *)
let continues ~lang s a b next =
  let n = String.length s in
  next < n
  &&
  let c = cp s next in
  is_lower c
  || b - a = 1
     && s.[a] = '.'
     &&
     let tok = token_before s a in
     let initial = Utf8.length tok = 1 && Utf8.word (cp tok 0) && not (all_digits tok) in
     Hashtbl.mem abbreviations tok
     || (Hashtbl.mem numbered tok && c >= 0x30 && c <= 0x39)
     || (initial && Utf8.word c && (not (is_lower c)) && Utf8.length tok = 1)
     || lang = "de" && all_digits tok
        && String.length tok <= 2
        &&
        let w, _ = word_at s next in
        List.mem w months_de || Utf8.word c

let sentences ?(lang = "") s =
  let n = String.length s in
  let out = ref [] in
  let emit a b =
    (* Trim white space and line breaks off both ends. *)
    let rec l i =
      if i < b && (space (cp s i) || s.[i] = '\n') then l (i + snd (Utf8.decode s i)) else i
    in
    let rec r i =
      if i > a then
        let p = Utf8.prev s i in
        if space (cp s p) || s.[p] = '\n' then r p else i
      else i
    in
    let a' = l a in
    let b' = if a' >= b then a' else r b in
    if b' > a' then out := (a', b') :: !out
  in
  let rec past pred j =
    if j >= n then j else if pred (cp s j) then past pred (j + snd (Utf8.decode s j)) else j
  in
  let rec go start i =
    if i >= n then emit start n
    else
      let c, l = Utf8.decode s i in
      if c = 0x0a then (
        emit start i;
        go (i + 1) (i + 1))
      else if ender c then
        let e = past ender i in
        let j = past closer e in
        if j >= n then emit start n
        else if space (cp s j) || s.[j] = '\n' then
          let k = past (fun c -> space c) j in
          if k < n && s.[k] <> '\n' && continues ~lang s i e k then go start k
          else (
            emit start j;
            go k k)
        else go start j
      else go start (i + l)
  in
  go 0 0;
  List.rev !out

let sentence_texts ?lang s = List.map (fun (a, b) -> String.sub s a (b - a)) (sentences ?lang s)

(* ── Tests ── *)

let%test "words keep inner apostrophes, not a closing quote" =
  words "It's a dog’s life, 42 times; 'quoted' rock'n'roll."
  = [ "It's"; "a"; "dog’s"; "life"; "42"; "times"; "quoted"; "rock'n'roll" ]
  && word_count "It's a dog’s life" = 4
  && words "" = []

let%test "sentences end at a mark and white space, behind closing quotes" =
  sentence_texts "One. Two?! \"Three.\" Four… Five 3.5 six"
  = [ "One."; "Two?!"; "\"Three.\""; "Four…"; "Five 3.5 six" ]
  && sentence_texts "Sie fragte: \u{201E}Kommt er?\u{201C} Dann ging sie."
     = [ "Sie fragte: \u{201E}Kommt er?\u{201C}"; "Dann ging sie." ]
  && sentence_texts "" = []
  && sentence_texts "  \n " = []

let%test "a line break ends a sentence; spans leave the white space out" =
  sentences "Title line\n  Body one. Body two." = [ (0, 10); (13, 22); (23, 32) ]

let%test "no break before a lowercase word, after an abbreviation or an initial" =
  sentence_texts "Fruit, e.g. apples, is good. Wait… then go."
  = [ "Fruit, e.g. apples, is good."; "Wait… then go." ]
  && sentence_texts "Ich esse z. B. Äpfel. Dr. Weber kommt. J. K. Rowling schrieb."
     = [ "Ich esse z. B. Äpfel."; "Dr. Weber kommt."; "J. K. Rowling schrieb." ]

let%test "German days and ordinals before a word stay inside the sentence" =
  sentence_texts ~lang:"de"
    "Am 24. Dezember kam sie. Das 3. Kapitel fehlt. Er wurde 1979 geboren. Dann ging er."
  = [
      "Am 24. Dezember kam sie."; "Das 3. Kapitel fehlt."; "Er wurde 1979 geboren."; "Dann ging er.";
    ]
  && sentence_texts ~lang:"en" "She was 24. Then she left." = [ "She was 24."; "Then she left." ]

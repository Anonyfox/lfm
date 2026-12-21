(* Slugs: one spelling for every file name and URL segment lfm derives from a name. *)

(* A Latin letter as ASCII: German ones spelled out, others without their accents. The text is
   lowercase already. *)
let ascii = function
  | 0xe4 -> "ae"
  | 0xf6 -> "oe"
  | 0xfc -> "ue"
  | 0xdf -> "ss"
  | 0xe6 -> "ae"
  | 0x153 -> "oe"
  | 0xf8 -> "o"
  | 0x142 -> "l"
  | 0x111 -> "d"
  | 0xf0 -> "d"
  | 0xfe -> "th"
  | c -> (
      match c with
      | 0xe0 | 0xe1 | 0xe2 | 0xe3 | 0xe5 | 0x101 | 0x103 | 0x105 -> "a"
      | 0xe7 | 0x107 | 0x109 | 0x10b | 0x10d -> "c"
      | 0x10f -> "d"
      | 0xe8 | 0xe9 | 0xea | 0xeb | 0x113 | 0x115 | 0x117 | 0x119 | 0x11b -> "e"
      | 0x11d | 0x11f | 0x121 | 0x123 -> "g"
      | 0x125 | 0x127 -> "h"
      | 0xec | 0xed | 0xee | 0xef | 0x129 | 0x12b | 0x12d | 0x12f | 0x131 -> "i"
      | 0x135 -> "j"
      | 0x137 -> "k"
      | 0x13a | 0x13c | 0x13e | 0x140 -> "l"
      | 0xf1 | 0x144 | 0x146 | 0x148 -> "n"
      | 0xf2 | 0xf3 | 0xf4 | 0xf5 | 0x14d | 0x14f | 0x151 -> "o"
      | 0x155 | 0x157 | 0x159 -> "r"
      | 0x15b | 0x15d | 0x15f | 0x161 -> "s"
      | 0x163 | 0x165 | 0x167 -> "t"
      | 0xf9 | 0xfa | 0xfb | 0x169 | 0x16b | 0x16d | 0x16f | 0x171 | 0x173 -> "u"
      | 0x175 -> "w"
      | 0xfd | 0xff | 0x177 -> "y"
      | 0x17a | 0x17c | 0x17e -> "z"
      | _ -> "")

let make ?max ~fallback name =
  let s = Utf8.lowercase name in
  let n = String.length s in
  let b = Buffer.create n in
  let dash = ref false in
  let add piece =
    if piece = "" then dash := true
    else (
      if !dash && Buffer.length b > 0 then Buffer.add_char b '-';
      dash := false;
      Buffer.add_string b piece)
  in
  let rec go i =
    if i < n then
      match s.[i] with
      | ('a' .. 'z' | '0' .. '9') as c ->
          add (String.make 1 c);
          go (i + 1)
      | c when Char.code c < 0x80 ->
          dash := true;
          go (i + 1)
      | _ ->
          let c = Utf8.code s i and l = Utf8.size s i in
          add (ascii c);
          go (i + l)
  in
  go 0;
  let s = Buffer.contents b in
  let s =
    match max with
    | Some m when String.length s > m -> (
        let cut = String.sub s 0 m in
        match String.rindex_opt cut '-' with Some i when i > 20 -> String.sub cut 0 i | _ -> cut)
    | _ -> s
  in
  (* A cut can end in a dash; a slug never does. *)
  let s = if String.ends_with ~suffix:"-" s then String.sub s 0 (String.length s - 1) else s in
  if s = "" then fallback else s

let%test "letters and digits joined by single dashes, Latin letters spelled in ASCII" =
  make ~fallback:"page" "  Hello  World!" = "hello-world"
  && make ~fallback:"page" "Blog_Posts" = "blog-posts"
  && make ~fallback:"book" "\xc3\x9cber die Stra\xc3\x9fe, Caf\xc3\xa9 2027"
     = "ueber-die-strasse-cafe-2027"
  && make ~fallback:"book" "\xc5\x81\xc3\xb3d\xc5\xba \xc3\xa0 \xc3\xa7a" = "lodz-a-ca"
  && make ~fallback:"book" "!!!" = "book"
  && make ~max:60 ~fallback:"printable" "K\xc3\xbcchen-Mappe: 2027" = "kuechen-mappe-2027"
  && make ~max:60 ~fallback:"printable" "Stra\xc3\x9fe & Gr\xc3\xbc\xc3\x9fe" = "strasse-gruesse"
  && make ~fallback:"book" "\xe2\x80\x9eA\xe2\x80\x9c \xe2\x80\x94 B" = "a-b"

let%test "a cap cuts at a dash past the first 20 bytes, never leaving one at the end" =
  let s = make ~max:60 ~fallback:"x" (String.make 80 'a' ^ " b") in
  String.length s = 60
  && make ~max:30 ~fallback:"x" "abcdefghij abcdefghij abcdefghij abcdefghij"
     = "abcdefghij-abcdefghij"
  && make ~max:11 ~fallback:"x" "abcdefghij abc" = "abcdefghij"

let%prop "any text gives a slug: lowercase ASCII letters and digits, single dashes inside" =
  Fennec_hunt_prop.forall ~count:300 QCheck2.Gen.string_small (fun s ->
      let r = make ~max:60 ~fallback:"x" s in
      r <> ""
      && String.length r <= 60
      && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) r
      && r.[0] <> '-'
      && r.[String.length r - 1] <> '-'
      && not (Text.contains r "--"))

let devices =
  [ "con"; "prn"; "aux"; "nul" ]
  @ List.concat_map
      (fun d -> [ "com" ^ d; "lpt" ^ d ])
      [ "1"; "2"; "3"; "4"; "5"; "6"; "7"; "8"; "9" ]

let file_name ~fallback title ext =
  let b = Buffer.create (String.length title) in
  String.iter
    (fun c ->
      if Char.code c >= 0x20 && Char.code c <> 0x7f && not (String.contains {|/\:*?"<>||} c) then
        Buffer.add_char b c)
    title;
  let trim s =
    let n = ref (String.length s) in
    while !n > 0 && (s.[!n - 1] = '.' || s.[!n - 1] = ' ') do
      decr n
    done;
    String.trim (String.sub s 0 !n)
  in
  let clean = trim (Buffer.contents b) in
  let clean =
    if String.length clean <= 120 then clean
    else
      (* Back to the start of the code point at byte 120. *)
      let k = ref 120 in
      while !k > 0 && Char.code clean.[!k] land 0xC0 = 0x80 do
        decr k
      done;
      trim (String.sub clean 0 !k)
  in
  let clean = if clean = "" then fallback else clean in
  (* Windows reads the part before the first dot as the name, so a device stays one with any
     extension: the mark goes after it. *)
  let k = Option.value ~default:(String.length clean) (String.index_opt clean '.') in
  let stem = String.sub clean 0 k in
  (if List.mem (String.lowercase_ascii (String.trim stem)) devices then
     stem ^ "_" ^ String.sub clean k (String.length clean - k)
   else clean)
  ^ "." ^ ext

let%test "file names drop what systems refuse and keep the rest as written" =
  file_name ~fallback:"Deck" "Drill: Night" "pptx" = "Drill Night.pptx"
  && file_name ~fallback:"Deck" " /?* " "pdf" = "Deck.pdf"
  && file_name ~fallback:"Deck" "Fire drill..." "pdf" = "Fire drill.pdf"
  && file_name ~fallback:"Deck" "Über Ärger" "pdf" = "Über Ärger.pdf"
  && file_name ~fallback:"Deck" "con" "docx" = "con_.docx"
  && file_name ~fallback:"Deck" "COM1.notes" "pdf" = "COM1_.notes.pdf"
  && file_name ~fallback:"Deck" "Console" "pdf" = "Console.pdf"
  && String.length (file_name ~fallback:"D" (String.concat "" (List.init 100 (fun _ -> "é"))) "pdf")
     = 124

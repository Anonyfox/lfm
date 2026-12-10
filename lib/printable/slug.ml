open Lfm_base

(* A file name from the printable's name: lowercase letters and digits joined by "-", German letters
   spelled out, at most 60 characters, cut at a word. *)
let of_name name =
  let s =
    List.fold_left
      (fun s (a, b) -> Text.replace_all s ~sub:a ~by:b)
      (Utf8.lowercase name)
      [
        ("ä", "ae");
        ("ö", "oe");
        ("ü", "ue");
        ("ß", "ss");
        ("é", "e");
        ("è", "e");
        ("à", "a");
        ("ç", "c");
      ]
  in
  let b = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      match c with
      | 'a' .. 'z' | '0' .. '9' -> Buffer.add_char b c
      | _ ->
          if Buffer.length b > 0 && Buffer.nth b (Buffer.length b - 1) <> '-' then
            Buffer.add_char b '-')
    s;
  let s = Buffer.contents b in
  let s = if String.ends_with ~suffix:"-" s then String.sub s 0 (String.length s - 1) else s in
  let s =
    if String.length s <= 60 then s
    else
      let cut = String.sub s 0 60 in
      match String.rindex_opt cut '-' with Some i when i > 20 -> String.sub cut 0 i | _ -> cut
  in
  if s = "" then "printable" else s

let%test
    "names fold to file names: German letters spelled out, at most 60 characters, cut at a word" =
  of_name "Küchen-Mappe: 2027" = "kuechen-mappe-2027"
  && of_name "Straße & Grüße" = "strasse-gruesse"
  && String.length (of_name (String.make 80 'a' ^ " b")) <= 60
  && of_name "!!!" = "printable"

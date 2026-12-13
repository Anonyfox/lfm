let string s =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter
    (function
      | ('"' | '\\') as c ->
          Buffer.add_char b '\\';
          Buffer.add_char b c
      | c when Char.code c < 0x20 || c = '\x7f' -> Printf.bprintf b "\\%x " (Char.code c)
      | c -> Buffer.add_char b c)
    s;
  Buffer.add_char b '"';
  Buffer.contents b

let family name generic = if name = "" then generic else string name ^ "," ^ generic

let faces ?(inline = true) fonts families =
  let b = Buffer.create 4096 in
  List.iter
    (fun fam ->
      List.iter
        (fun (f : Fonts.face) ->
          let src =
            if inline then
              let mime =
                if Filename.check_suffix (String.lowercase_ascii f.file) ".otf" then "font/otf"
                else "font/ttf"
              in
              "data:" ^ mime ^ ";base64," ^ Lfm_base.Base64.encode f.bytes
            else string (Fonts.folder ^ "/" ^ f.file)
          in
          Printf.bprintf b "@font-face{font-family:%s;src:url(%s);font-weight:%d;font-style:%s}\n"
            (string fam) src f.face.weight
            (if f.face.italic then "italic" else "normal"))
        (List.sort
           (fun (a : Fonts.face) (c : Fonts.face) ->
             compare (Sfnt.slot_name a.face.slot, a.file) (Sfnt.slot_name c.face.slot, c.file))
           (Fonts.of_family fonts fam)))
    (List.fold_left (fun acc f -> if List.mem f acc then acc else f :: acc) [] families |> List.rev);
  Buffer.contents b

let pt mm = mm *. 72. /. 25.4

let%test "names quote safely; a stack falls back to its generic family" =
  string {|Ex "Bold" \ Pro|} = {|"Ex \"Bold\" \\ Pro"|}
  && string "a\nb" = "\"a\\a b\""
  && family "Lora" "serif" = "\"Lora\",serif"
  && family "" "serif" = "serif"
  && Float.abs (pt 25.4 -. 72.) < 1e-9

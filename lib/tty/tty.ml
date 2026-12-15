type caps = { color : bool; links : bool }

let plain = { color = false; links = false }

let detect fd =
  let tty = try Unix.isatty fd with Unix.Unix_error _ -> false in
  let term = Option.value ~default:"" (Sys.getenv_opt "TERM") in
  let no_color = match Sys.getenv_opt "NO_COLOR" with Some s -> s <> "" | None -> false in
  let usable = tty && term <> "dumb" && term <> "" in
  { color = usable && not no_color; links = usable }

type style = Bold | Dim | Red | Yellow | Green

let code = function Bold -> "1" | Dim -> "2" | Red -> "31" | Yellow -> "33" | Green -> "32"
let styled caps st s = if caps.color then "\027[" ^ code st ^ "m" ^ s ^ "\027[0m" else s
let link caps ~url s = if caps.links then "\027]8;;" ^ url ^ "\027\\" ^ s ^ "\027]8;;\027\\" else s

(* Text from outside lfm (folder names, template text, config keys) as it may reach a terminal:
   control characters other than the line break become "?", the C1 ones (U+0080 to U+009F, CSI
   among them) and bytes that are not UTF-8 included, so none can move the cursor, recolour or
   retitle the terminal. *)
let printable s =
  let n = String.length s in
  let control c = (c < ' ' && c <> '\n') || c = '\127' in
  if String.for_all (fun c -> (c >= ' ' && c < '\127') || c = '\n') s then s
  else
    let b = Buffer.create n in
    let rec go i =
      if i < n then (
        let c = s.[i] in
        if Char.code c < 0x80 then (
          Buffer.add_char b (if control c then '?' else c);
          go (i + 1))
        else
          let d = String.get_utf_8_uchar s i in
          let len = Uchar.utf_decode_length d in
          let u = Uchar.to_int (Uchar.utf_decode_uchar d) in
          if (not (Uchar.utf_decode_is_valid d)) || (u >= 0x80 && u <= 0x9f) then
            Buffer.add_char b '?'
          else Buffer.add_substring b s i len;
          go (i + len))
    in
    go 0;
    Buffer.contents b

let%test "plain output carries no escape codes" =
  styled plain Red "x" = "x" && link plain ~url:"file:///a" "a" = "a"

let%test "text from outside cannot steer the terminal" =
  printable "a\027[31mb\nc\007\127" = "a?[31mb\nc??" && printable "plain" == "plain"

external width : Unix.file_descr -> int = "lfm_tty_width"

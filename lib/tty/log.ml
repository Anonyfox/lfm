external width_of : Unix.file_descr -> int = "lfm_tty_width"

type t = {
  out : string -> unit;
  caps : Tty.caps;
  width : unit -> int;
  mutable pinned : string list;
  mutable shown : int;  (** Lines the pinned region occupies on screen now. *)
}

let create ?(width = fun () -> width_of Unix.stdout) ~out caps =
  { out; caps; width; pinned = []; shown = 0 }

let caps t = t.caps

(* A text as its pieces: escape sequences, copied whole and taking no column (CSI colour up to its
   final byte, OSC links up to their terminator), and characters, each UTF-8 sequence one column. *)
let pieces s =
  let n = String.length s in
  let rec go i acc =
    if i >= n then List.rev acc
    else if s.[i] = '\027' && i + 1 < n && s.[i + 1] = '[' then (
      let j = ref (i + 2) in
      while !j < n && not (s.[!j] >= '@' && s.[!j] <= '~') do
        incr j
      done;
      let stop = min n (!j + 1) in
      go stop (`Escape (String.sub s i (stop - i)) :: acc))
    else if s.[i] = '\027' && i + 1 < n && s.[i + 1] = ']' then (
      let j = ref (i + 2) in
      while
        !j < n && s.[!j] <> '\007' && not (s.[!j] = '\027' && !j + 1 < n && s.[!j + 1] = '\\')
      do
        incr j
      done;
      let stop = if !j < n && s.[!j] = '\007' then !j + 1 else min n (!j + 2) in
      go stop (`Escape (String.sub s i (stop - i)) :: acc))
    else
      let len =
        match s.[i] with
        | '\xc0' .. '\xdf' -> 2
        | '\xe0' .. '\xef' -> 3
        | '\xf0' .. '\xf7' -> 4
        | _ -> 1
      in
      let len = min len (n - i) in
      go (i + len) (`Char (String.sub s i len) :: acc)
  in
  go 0 []

let fit width s =
  let ps = pieces s in
  let columns = List.length (List.filter (function `Char _ -> true | `Escape _ -> false) ps) in
  if width <= 0 || columns <= width then s
  else
    (* Room for the ellipsis; a colour or a link open at the cut is closed after it. *)
    let b = Buffer.create (String.length s) in
    let styled = ref false and link = ref false in
    let rec take cols = function
      | [] -> ()
      | `Escape e :: rest ->
          Buffer.add_string b e;
          if String.starts_with ~prefix:"\027[" e then styled := true
          else if String.starts_with ~prefix:"\027]8;" e then
            link := not (String.starts_with ~prefix:"\027]8;;\027" e || e = "\027]8;;\007");
          take cols rest
      | `Char c :: rest -> if cols < width - 1 then (Buffer.add_string b c; take (cols + 1) rest)
    in
    take 0 ps;
    Buffer.add_string b "\xe2\x80\xa6";
    if !link then Buffer.add_string b "\027]8;;\027\\";
    if !styled then Buffer.add_string b "\027[0m";
    Buffer.contents b
[@@ocamlformat "disable"]

let interactive t = t.caps.links

let erase t =
  if t.shown > 0 then t.out (Printf.sprintf "\027[%dA\r\027[J" t.shown);
  t.shown <- 0

let draw t =
  if t.pinned <> [] then (
    let w = t.width () in
    let w = if w <= 0 then 80 else w in
    t.out (String.concat "" (List.map (fun l -> fit w l ^ "\n") t.pinned));
    t.shown <- List.length t.pinned)

let line ?pin t s =
  if interactive t then (
    erase t;
    Option.iter (fun l -> t.pinned <- l) pin;
    t.out (s ^ "\n");
    draw t)
  else t.out (s ^ "\n")

let pin t lines =
  if interactive t && lines <> t.pinned then (
    erase t;
    t.pinned <- lines;
    draw t)

let%test "fit: plain text cut with an ellipsis; escapes kept whole and closed" =
  fit 5 "abcdefgh" = "abcd\xe2\x80\xa6"
  && fit 10 "short" = "short"
  && fit 4 "\027[31mabcdef\027[0m" = "\027[31mabc\xe2\x80\xa6\027[0m"
  && fit 3 "\xc3\xa4\xc3\xb6\xc3\xbc\xc3\x9f" = "\xc3\xa4\xc3\xb6\xe2\x80\xa6"
  && fit 4 "\027]8;;file:///a\027\\abcdef\027]8;;\027\\"
     = "\027]8;;file:///a\027\\abc\xe2\x80\xa6\027]8;;\027\\"

let%test "in a terminal the pinned lines follow every log line; piped, only the log is written" =
  let buf = Buffer.create 64 in
  let term =
    create ~width:(fun () -> 20) ~out:(Buffer.add_string buf) { color = false; links = true }
  in
  pin term [ "1 error" ];
  line term "event";
  pin term [];
  let shown = Buffer.contents buf in
  let piped = Buffer.create 64 in
  let p = create ~out:(Buffer.add_string piped) Tty.plain in
  pin p [ "1 error" ];
  line p "event";
  shown = "1 error\n\027[1A\r\027[Jevent\n1 error\n\027[1A\r\027[J"
  && Buffer.contents piped = "event\n"

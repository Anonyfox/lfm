(* The table and the register as native ints (CRC-32 fits in 32 of their 63 bits): no boxed
   Int32 per byte, so a megabyte of sheet XML takes about a millisecond. Built when the program
   starts: 256 ints, and archives are written from several domains at once. *)
let table =
  Array.init 256 (fun n ->
      let c = ref n in
      for _ = 0 to 7 do
        c := if !c land 1 <> 0 then 0xEDB88320 lxor (!c lsr 1) else !c lsr 1
      done;
      !c)

let crc32 s =
  let t = table in
  let c = ref 0xFFFFFFFF in
  for i = 0 to String.length s - 1 do
    c := Array.unsafe_get t (!c lxor Char.code (String.unsafe_get s i) land 0xFF) lxor (!c lsr 8)
  done;
  Int32.of_int (!c lxor 0xFFFFFFFF)

(* 2020-01-01 00:00 in DOS time: every archive of the same files is the same bytes. *)
let dos_date = ((2020 - 1980) lsl 9) lor (1 lsl 5) lor 1

type compressor = string list -> (string * int32) list option

(* Formats whose bytes are compressed already: deflate only spends time on them. *)
let compressed_already name =
  match String.lowercase_ascii (Filename.extension name) with
  | ".jpg" | ".jpeg" | ".png" | ".webp" | ".gif" | ".avif" | ".woff" | ".woff2" | ".zip" | ".gz"
  | ".xlsx" | ".docx" | ".pptx" | ".epub" | ".mp3" | ".mp4" ->
      true
  | _ -> false

let tried name data = name <> "mimetype" && data <> "" && not (compressed_already name)

(* Entries as they go into the archive: (name, method, data, CRC, uncompressed size). Sizes in
   every local header, no data descriptor, no extra field, version 2.0 made and needed. *)
let write ~date ~flag entries =
  let total = List.fold_left (fun a (n, _, z, _, _) -> a + String.length z + 2 * String.length n + 76) 22 entries in
  let b = Buffer.create total in
  let u16 n = Buffer.add_uint16_le b n and u32 n = Buffer.add_int32_le b n in
  let central = Buffer.create 1024 in
  let c16 n = Buffer.add_uint16_le central n and c32 n = Buffer.add_int32_le central n in
  List.iter
    (fun (name, meth, data, crc, raw) ->
      let offset = Buffer.length b in
      let size = Int32.of_int (String.length data) and raw = Int32.of_int raw in
      (* Bit 11: names are UTF-8. *)
      u32 0x04034b50l; u16 20; u16 (flag name); u16 meth; u16 0; u16 date; u32 crc; u32 size; u32 raw;
      u16 (String.length name); u16 0;
      Buffer.add_string b name;
      Buffer.add_string b data;
      c32 0x02014b50l; c16 20; c16 20; c16 (flag name); c16 meth; c16 0; c16 date; c32 crc; c32 size;
      c32 raw; c16 (String.length name); c16 0; c16 0; c16 0; c16 0; c32 0l;
      c32 (Int32.of_int offset);
      Buffer.add_string central name)
    entries;
  let at = Buffer.length b in
  Buffer.add_buffer b central;
  let n = List.length entries in
  u32 0x06054b50l; u16 0; u16 0; u16 n; u16 n;
  u32 (Int32.of_int (Buffer.length central));
  u32 (Int32.of_int at);
  u16 0;
  Buffer.contents b
[@@ocamlformat "disable"]

let unique files =
  let seen = Hashtbl.create 64 in
  List.filter
    (fun (n, _) ->
      if Hashtbl.mem seen n then false
      else (
        Hashtbl.replace seen n ();
        true))
    files

(* Every entry worth it compressed in one call (the compressor may use threads), then each written
   as method 8 or, when that is no smaller, stored. *)
let prepare ?deflate files =
  let packed =
    match deflate with
    | None -> None
    | Some f -> (
        let inputs = List.filter_map (fun (n, d) -> if tried n d then Some d else None) files in
        if inputs = [] then None
        else
          match f inputs with
          | Some out when List.length out = List.length inputs -> Some out
          | _ -> None)
  in
  let rest = ref (Option.value packed ~default:[]) in
  List.map
    (fun (name, data) ->
      let raw = String.length data in
      match packed with
      | Some _ when tried name data -> (
          match !rest with
          | (z, crc) :: more ->
              rest := more;
              if String.length z < raw then (name, 8, z, crc, raw) else (name, 0, data, crc, raw)
          | [] -> (name, 0, data, crc32 data, raw))
      | _ -> (name, 0, data, crc32 data, raw))
    files

let ordered ?deflate files =
  write ~date:dos_date ~flag:(fun _ -> 0x0800) (prepare ?deflate (unique files))

type entry =
  | File of string * string
  | Deflated of { name : string; data : string; crc : int32; size : int }

let entry_name = function File (n, _) -> n | Deflated d -> d.name
let ascii s = String.for_all (fun c -> Char.code c < 0x80) s

let pack ?deflate ~date:(year, month, day) entries =
  let date = ((year - 1980) lsl 9) lor (month lsl 5) lor day in
  let seen = Hashtbl.create 64 in
  let entries =
    List.filter
      (fun e ->
        let n = entry_name e in
        if Hashtbl.mem seen n then false
        else (
          Hashtbl.replace seen n ();
          true))
      entries
  in
  let files =
    List.filter_map (function File (n, d) -> Some (n, d) | Deflated _ -> None) entries
  in
  let rest = ref (prepare ?deflate files) in
  let entries =
    List.map
      (function
        | Deflated d -> (d.name, 8, d.data, d.crc, d.size)
        | File _ -> (
            match !rest with
            | e :: more ->
                rest := more;
                e
            | [] -> assert false))
      entries
  in
  (* Bit 11 only where a name needs it, as Go lfm's archives Word opened. *)
  write ~date ~flag:(fun n -> if ascii n then 0 else 0x0800) entries

(* The central directory, read back: what each entry claims. *)
let entries z =
  let n = String.length z in
  let u16 i = String.get_uint16_le z i and u32 i = Int32.to_int (String.get_int32_le z i) land 0xFFFFFFFF in
  if n < 22 || u32 (n - 22) <> 0x06054b50 then None
  else
    let count = u16 (n - 22 + 10) and at = u32 (n - 22 + 16) in
    let rec go i k acc =
      if k = count then Some (List.rev acc)
      else if i + 46 > n || u32 i <> 0x02014b50 then None
      else
        let ln = u16 (i + 28) and extra = u16 (i + 30) and comment = u16 (i + 32) in
        if i + 46 + ln > n then None
        else
          go (i + 46 + ln + extra + comment) (k + 1)
            ((String.sub z (i + 46) ln, u16 (i + 10), u32 (i + 20), u32 (i + 24)) :: acc)
    in
    go at 0 []
[@@ocamlformat "disable"]

let store ?deflate files =
  ordered ?deflate (List.sort_uniq (fun (a, _) (b, _) -> compare a b) files)

(* ── Reading ── *)

exception Bad of string

let bad m = raise (Bad m)

(* Huffman tables as counts per length and symbols by code (zlib's puff): small, and fast enough
   for the parts a check reads. *)
type huff = { count : int array; symbol : int array }

let huff lengths n =
  let count = Array.make 16 0 and symbol = Array.make n 0 in
  for i = 0 to n - 1 do
    count.(lengths.(i)) <- count.(lengths.(i)) + 1
  done;
  let offs = Array.make 16 0 in
  for l = 1 to 14 do
    offs.(l + 1) <- offs.(l) + count.(l)
  done;
  for i = 0 to n - 1 do
    if lengths.(i) <> 0 then (
      symbol.(offs.(lengths.(i))) <- i;
      offs.(lengths.(i)) <- offs.(lengths.(i)) + 1)
  done;
  count.(0) <- 0;
  { count; symbol }

let base_len =
  [| 3; 4; 5; 6; 7; 8; 9; 10; 11; 13; 15; 17; 19; 23; 27; 31; 35; 43; 51; 59; 67; 83; 99; 115; 131;
     163; 195; 227; 258 |]
[@@ocamlformat "disable"]

let extra_len =
  [| 0; 0; 0; 0; 0; 0; 0; 0; 1; 1; 1; 1; 2; 2; 2; 2; 3; 3; 3; 3; 4; 4; 4; 4; 5; 5; 5; 5; 0 |]
[@@ocamlformat "disable"]

let base_dist =
  [| 1; 2; 3; 4; 5; 7; 9; 13; 17; 25; 33; 49; 65; 97; 129; 193; 257; 385; 513; 769; 1025; 1537;
     2049; 3073; 4097; 6145; 8193; 12289; 16385; 24577 |]
[@@ocamlformat "disable"]

let extra_dist =
  [| 0; 0; 0; 0; 1; 1; 2; 2; 3; 3; 4; 4; 5; 5; 6; 6; 7; 7; 8; 8; 9; 9; 10; 10; 11; 11; 12; 12; 13; 13 |]
[@@ocamlformat "disable"]

(* The fixed Huffman tables, built when the module loads: microseconds, and never a lazy value two
   domains could force at once. *)
let fixed =
  let l = Array.make 288 0 in
  for i = 0 to 287 do
    l.(i) <- (if i < 144 then 8 else if i < 256 then 9 else if i < 280 then 7 else 8)
  done;
  (huff l 288, huff (Array.make 30 5) 30)

exception Enough

let inflate ?limit src =
  let n = String.length src in
  let pos = ref 0 and bitbuf = ref 0 and bitcnt = ref 0 in
  let out = Buffer.create ((4 * n) + 64) in
  let full () = match limit with Some l -> Buffer.length out >= l | None -> false in
  let bits k =
    while !bitcnt < k do
      if !pos >= n then bad "the data ends early";
      bitbuf := !bitbuf lor (Char.code src.[!pos] lsl !bitcnt);
      incr pos;
      bitcnt := !bitcnt + 8
    done;
    let v = !bitbuf land ((1 lsl k) - 1) in
    bitbuf := !bitbuf lsr k;
    bitcnt := !bitcnt - k;
    v
  in
  let decode h =
    let code = ref 0 and first = ref 0 and index = ref 0 and result = ref (-1) and len = ref 1 in
    while !result < 0 do
      if !len > 15 then bad "a code is no Huffman code";
      code := !code lor bits 1;
      let c = h.count.(!len) in
      if !code - c < !first then result := h.symbol.(!index + (!code - !first))
      else (
        index := !index + c;
        first := (!first + c) lsl 1;
        code := !code lsl 1;
        incr len)
    done;
    !result
  in
  let codes lit dist =
    let stop = ref false in
    while not !stop do
      let sym = decode lit in
      if sym < 256 then Buffer.add_char out (Char.chr sym)
      else if sym = 256 then stop := true
      else
        let sym = sym - 257 in
        if sym >= 29 then bad "a length code is out of range";
        let len = base_len.(sym) + bits extra_len.(sym) in
        let ds = decode dist in
        if ds >= 30 then bad "a distance code is out of range";
        let d = base_dist.(ds) + bits extra_dist.(ds) in
        let have = Buffer.length out in
        if d > have then bad "a distance reaches before the start";
        for _ = 1 to len do
          Buffer.add_char out (Buffer.nth out (Buffer.length out - d))
        done;
        if full () then raise Enough
    done
  in
  let order = [| 16; 17; 18; 0; 8; 7; 9; 6; 10; 5; 11; 4; 12; 3; 13; 2; 14; 1; 15 |] in
  let dynamic () =
    let nlen = bits 5 + 257 in
    let ndist = bits 5 + 1 in
    let ncode = bits 4 + 4 in
    if nlen > 286 || ndist > 30 then bad "too many codes";
    let lengths = Array.make 320 0 in
    for i = 0 to ncode - 1 do
      lengths.(order.(i)) <- bits 3
    done;
    let lencode = huff lengths 19 in
    let lengths = Array.make 320 0 in
    let i = ref 0 in
    while !i < nlen + ndist do
      let sym = decode lencode in
      if sym < 16 then (
        lengths.(!i) <- sym;
        incr i)
      else
        let v, rep =
          if sym = 16 then (
            if !i = 0 then bad "a repeat with nothing before it";
            (lengths.(!i - 1), 3 + bits 2))
          else if sym = 17 then (0, 3 + bits 3)
          else (0, 11 + bits 7)
        in
        if !i + rep > nlen + ndist then bad "too many lengths";
        for _ = 1 to rep do
          lengths.(!i) <- v;
          incr i
        done
    done;
    let lit = huff (Array.sub lengths 0 nlen) nlen in
    let dist = huff (Array.sub lengths nlen ndist) ndist in
    codes lit dist
  in
  match
    let last = ref false in
    while not !last do
      last := bits 1 = 1;
      match bits 2 with
      | 0 ->
          bitbuf := 0;
          bitcnt := 0;
          if !pos + 4 > n then bad "the data ends early";
          let len = String.get_uint16_le src !pos and nlen = String.get_uint16_le src (!pos + 2) in
          if len <> lnot nlen land 0xFFFF then bad "a stored block's length is damaged";
          pos := !pos + 4;
          if !pos + len > n then bad "the data ends early";
          Buffer.add_substring out src !pos len;
          pos := !pos + len;
          if full () then raise Enough
      | 1 ->
          let lit, dist = fixed in
          codes lit dist
      | 2 -> dynamic ()
      | _ -> bad "a block type is invalid"
    done
  with
  | () -> Ok (Buffer.contents out)
  | exception Enough -> Ok (Buffer.contents out)
  | exception Bad m -> Error m
  | exception Invalid_argument _ -> Error "a code is no Huffman code"

type header = {
  name : string;
  meth : int;  (** 0 stored, 8 deflated *)
  flags : int;
  made : int;  (** version made by, low byte: 20 is 2.0 *)
  needed : int;
  time : int;
  date : int;  (** DOS date, 0 for none *)
  crc : int32;
  data : string;  (** as stored *)
  size : int;
  extra : int;  (** extra field bytes, local and central *)
}

let read z =
  let n = String.length z in
  let u16 i = String.get_uint16_le z i and u32 i = Int32.to_int (String.get_int32_le z i) land 0xFFFFFFFF in
  try
    let rec find_end i = if i < 0 || i < n - 22 - 65535 then bad "no end of central directory" else if u32 i = 0x06054b50 then i else find_end (i - 1) in
    let e = find_end (n - 22) in
    let count = u16 (e + 10) and at = u32 (e + 16) in
    let rec go i k acc =
      if k = count then List.rev acc
      else if i + 46 > n || u32 i <> 0x02014b50 then bad "the central directory is cut off"
      else
        let ln = u16 (i + 28) and cx = u16 (i + 30) and cc = u16 (i + 32) in
        if i + 46 + ln > n then bad "the central directory is cut off";
        let name = String.sub z (i + 46) ln in
        let local = u32 (i + 42) and csize = u32 (i + 20) in
        if local + 30 > n || u32 local <> 0x04034b50 then bad (name ^ " has no local header");
        let lx = u16 (local + 28) in
        let start = local + 30 + u16 (local + 26) + lx in
        if start + csize > n then bad (name ^ " is cut off");
        let h =
          { name; meth = u16 (i + 10); flags = u16 (local + 6); made = u16 (i + 4) land 0xFF;
            needed = u16 (local + 4); time = u16 (local + 10); date = u16 (local + 12);
            crc = String.get_int32_le z (i + 16); data = String.sub z start csize;
            size = u32 (i + 24); extra = lx + cx }
        in
        go (i + 46 + ln + cx + cc) (k + 1) (h :: acc)
    in
    Ok (go at 0 [])
  with Bad m -> Error m | Invalid_argument _ -> Error "the archive is cut off"
[@@ocamlformat "disable"]

let contents h =
  match h.meth with
  | 0 -> if crc32 h.data = h.crc then Ok h.data else Error (h.name ^ ": the CRC-32 does not match")
  | 8 -> (
      match inflate h.data with
      | Error m -> Error (h.name ^ ": " ^ m)
      | Ok d when String.length d = h.size && crc32 d = h.crc -> Ok d
      | Ok _ -> Error (h.name ^ ": the size or CRC-32 does not match"))
  | m -> Error (Printf.sprintf "%s: compression method %d" h.name m)

let%test "ordered keeps the order given, the first of a repeated name" =
  let z =
    ordered
      [ ("mimetype", "application/epub+zip"); ("META-INF/container.xml", "x"); ("mimetype", "y") ]
  in
  String.sub z 30 8 = "mimetype" && Option.is_none (Text.find ~from:40 z "mimetypey")

let%test "CRC-32 as zip computes it" = crc32 "123456789" = 0xCBF43926l

let%test
    "an archive is the same bytes for the same files, in any order, and unzip reads it [budget \
     300ms: an unzip process]" =
  let a = store [ ("b.txt", "bee"); ("a.pdf", "%PDF-1.7 ä") ]
  and b = store [ ("a.pdf", "%PDF-1.7 ä"); ("b.txt", "bee") ] in
  a = b
  && Lfm_testkit.with_temp_dir "zip" (fun d ->
      let f = Filename.concat d "x.zip" in
      Fs.write_atomic f a;
      Sys.command (Printf.sprintf "unzip -tq %s >/dev/null 2>&1" (Filename.quote f)) = 0)

let%test
    "mimetype and compressed formats are never offered to the compressor; a failing or growing \
     compressor leaves entries stored" =
  let asked = ref [] in
  let grow inputs =
    asked := inputs;
    Some (List.map (fun d -> (d ^ "pad", crc32 d)) inputs)
  in
  let files =
    [ ("mimetype", "application/epub+zip"); ("a.xhtml", "<p>hi</p>"); ("b.jpg", "\xff\xd8") ]
  in
  let z = ordered ~deflate:grow files in
  !asked = [ "<p>hi</p>" ]
  && z = ordered files
  && ordered ~deflate:(fun _ -> None) files = z
  && Option.map (List.map (fun (n, m, _, _) -> (n, m))) (entries z)
     = Some [ ("mimetype", 0); ("a.xhtml", 0); ("b.jpg", 0) ]

let%test "inflate reads stored and fixed-Huffman blocks, and refuses damage" =
  inflate "\x01\x05\x00\xfa\xffhello" = Ok "hello"
  && inflate "\xcb\x48\xcd\xc9\xc9\x07\x00" = Ok "hello"
  && Result.is_error (inflate "\x01\x05\x00\xfb\xffhello")
  && Result.is_error (inflate "\xcb\x48")
  && Result.is_error (inflate "\x07")

let%test
    "pack: version 2.0, the date, UTF-8 flagged only where a name needs it, pre-deflated entries \
     as given; read gives it all back" =
  let z =
    pack ~date:(2026, 1, 1)
      [
        File ("a.xml", "<a/>");
        File ("ä.txt", "x");
        Deflated
          { name = "f.bin"; data = "\xcb\x48\xcd\xc9\xc9\x07\x00"; crc = crc32 "hello"; size = 5 };
        File ("a.xml", "again");
      ]
  in
  match read z with
  | Ok [ a; u; f ] ->
      a.name = "a.xml" && a.flags = 0 && u.flags = 0x800 && a.made = 20 && a.needed = 20
      && a.date = ((2026 - 1980) lsl 9) lor (1 lsl 5) lor 1
      && f.meth = 8 && a.extra = 0
      && contents f = Ok "hello"
      && contents a = Ok "<a/>"
      && pack ~date:(2026, 1, 1) [ File ("a.xml", "<a/>") ]
         = pack ~date:(2026, 1, 1) [ File ("a.xml", "<a/>") ]
  | _ -> false

let%test "read refuses what is no archive" = Result.is_error (read "PK\x03\x04 nothing")

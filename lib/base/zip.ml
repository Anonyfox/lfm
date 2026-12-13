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

let ordered ?deflate files =
  let seen = Hashtbl.create 64 in
  let files =
    List.filter
      (fun (n, _) ->
        if Hashtbl.mem seen n then false
        else (
          Hashtbl.replace seen n ();
          true))
      files
  in
  (* Every entry worth it compressed in one call (the compressor may use threads), then each
     written as method 8 or, when that is no smaller, stored. *)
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
  let entries =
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
  in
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
      u32 0x04034b50l; u16 20; u16 0x0800; u16 meth; u16 0; u16 dos_date; u32 crc; u32 size; u32 raw;
      u16 (String.length name); u16 0;
      Buffer.add_string b name;
      Buffer.add_string b data;
      c32 0x02014b50l; c16 20; c16 20; c16 0x0800; c16 meth; c16 0; c16 dos_date; c32 crc; c32 size;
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

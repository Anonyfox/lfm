let table =
  lazy
    (Array.init 256 (fun n ->
         let c = ref (Int32.of_int n) in
         for _ = 0 to 7 do
           c :=
             if Int32.logand !c 1l <> 0l then
               Int32.logxor 0xEDB88320l (Int32.shift_right_logical !c 1)
             else Int32.shift_right_logical !c 1
         done;
         !c))

let crc32 s =
  let t = Lazy.force table in
  let c = ref 0xFFFFFFFFl in
  String.iter
    (fun ch ->
      let i = Int32.to_int (Int32.logand (Int32.logxor !c (Int32.of_int (Char.code ch))) 0xFFl) in
      c := Int32.logxor t.(i) (Int32.shift_right_logical !c 8))
    s;
  Int32.logxor !c 0xFFFFFFFFl

(* 2020-01-01 00:00 in DOS time: every archive of the same files is the same bytes. *)
let dos_date = ((2020 - 1980) lsl 9) lor (1 lsl 5) lor 1

let ordered files =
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
  let b = Buffer.create 4096 in
  let u16 n = Buffer.add_uint16_le b n and u32 n = Buffer.add_int32_le b n in
  let central = Buffer.create 1024 in
  let c16 n = Buffer.add_uint16_le central n and c32 n = Buffer.add_int32_le central n in
  List.iter
    (fun (name, data) ->
      let offset = Buffer.length b in
      let crc = crc32 data and size = Int32.of_int (String.length data) in
      (* Bit 11: names are UTF-8. *)
      u32 0x04034b50l; u16 20; u16 0x0800; u16 0; u16 0; u16 dos_date; u32 crc; u32 size; u32 size;
      u16 (String.length name); u16 0;
      Buffer.add_string b name;
      Buffer.add_string b data;
      c32 0x02014b50l; c16 20; c16 20; c16 0x0800; c16 0; c16 0; c16 dos_date; c32 crc; c32 size;
      c32 size; c16 (String.length name); c16 0; c16 0; c16 0; c16 0; c32 0l;
      c32 (Int32.of_int offset);
      Buffer.add_string central name)
    files;
  let at = Buffer.length b in
  Buffer.add_buffer b central;
  let n = List.length files in
  u32 0x06054b50l; u16 0; u16 0; u16 n; u16 n;
  u32 (Int32.of_int (Buffer.length central));
  u32 (Int32.of_int at);
  u16 0;
  Buffer.contents b
[@@ocamlformat "disable"]

let store files = ordered (List.sort_uniq (fun (a, _) (b, _) -> compare a b) files)

let%test "ordered keeps the order given, the first of a repeated name" =
  let z =
    ordered
      [ ("mimetype", "application/epub+zip"); ("META-INF/container.xml", "x"); ("mimetype", "y") ]
  in
  String.sub z 30 8 = "mimetype" && Option.is_none (Lfm_base.Text.find ~from:40 z "mimetypey")

let%test "CRC-32 as zip computes it" = crc32 "123456789" = 0xCBF43926l

let%test
    "an archive is the same bytes for the same files, in any order, and unzip reads it [budget \
     300ms: an unzip process]" =
  let a = store [ ("b.txt", "bee"); ("a.pdf", "%PDF-1.7 ä") ]
  and b = store [ ("a.pdf", "%PDF-1.7 ä"); ("b.txt", "bee") ] in
  a = b
  && Lfm_testkit.with_temp_dir "zip" (fun d ->
      let f = Filename.concat d "x.zip" in
      Lfm_base.Fs.write_atomic f a;
      Sys.command (Printf.sprintf "unzip -tq %s >/dev/null 2>&1" (Filename.quote f)) = 0)

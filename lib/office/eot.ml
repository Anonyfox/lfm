let utf16le s =
  let b = Buffer.create (2 * String.length s) in
  let rec go i =
    if i < String.length s then begin
      let d = String.get_utf_8_uchar s i in
      Buffer.add_utf_16le_uchar b (Uchar.utf_decode_uchar d);
      go (i + Uchar.utf_decode_length d)
    end
  in
  go 0;
  Buffer.contents b

let of_font data =
  match (Sfnt.table_bytes data "OS/2", Sfnt.table_bytes data "head") with
  | Error e, _ | _, Error e -> Error e
  | Ok os2, Ok head when String.length os2 < 86 || String.length head < 12 ->
      Error "the font's OS/2 table lacks the code page ranges"
  | Ok os2, Ok head ->
      let h = Buffer.create 256 in
      let u8 v = Buffer.add_uint8 h v
      and u16 v = Buffer.add_uint16_le h v
      and u32 v = Buffer.add_int32_le h v
      and be16 s k = String.get_uint16_be s k
      and be32 s k = String.get_int32_be s k in
      u32 0l (* EOTSize, set below *);
      u32 (Int32.of_int (String.length data));
      u32 0x00020001l;
      u32 0l (* flags: not compressed, not XOR'ed *);
      Buffer.add_string h (String.sub os2 32 10) (* PANOSE *);
      u8 1 (* DEFAULT_CHARSET *);
      u8 (be16 os2 62 land 1);
      u32 (Int32.of_int (be16 os2 4)) (* weight *);
      u16 (be16 os2 8) (* fsType *);
      u16 0x504C;
      List.iter (fun k -> u32 (be32 os2 k)) [ 42; 46; 50; 54; 78; 82 ];
      u32 (be32 head 8) (* checkSumAdjustment *);
      for _ = 1 to 4 do
        u32 0l
      done;
      u16 0;
      List.iteri
        (fun i id ->
          if i > 0 then u16 0;
          let s = utf16le (Sfnt.name_string data id) in
          u16 (String.length s);
          Buffer.add_string h s)
        [ 1; 2; 5; 4 ];
      u16 0;
      u16 0 (* no root string *);
      Buffer.add_string h data;
      let out = Buffer.to_bytes h in
      Bytes.set_int32_le out 0 (Int32.of_int (Bytes.length out));
      Ok (Bytes.unsafe_to_string out)

(* ── Tests ── *)

let%fixture font name = Option.get (Lfm_base.Fs.read ("../book/data/fonts/" ^ name ^ ".bin"))

let%test "Lora's four faces: Go's EOT headers byte for byte, the file appended unchanged" =
  List.for_all
    (fun (name, size, sha) ->
      let data = font name in
      match of_font data with
      | Error _ -> false
      | Ok eot ->
          let header = String.sub eot 0 (String.length eot - String.length data) in
          String.length header = size
          && Digestif.SHA256.(to_hex (digest_string header)) = sha
          && String.sub eot size (String.length data) = data)
    [
      ("Lora-Regular", 172, "98d074ed15f2929b7a7c6e8ddccbdd157c47adad7cebb48dcc2140bb6f6574f4");
      ("Lora-Bold", 160, "344df92017a35fbb616935e8108ac7bcbf4c2a98d2e84890784a8f10b297c5a0");
      ("Lora-Italic", 168, "a10453e1fdf3049ae16fb8512c99abff7c879f4c4969f6010b154d4ad73fb290");
      ("Lora-BoldItalic", 188, "73fde050b8228e8244073e9fea0e552ea795b2228d2ff184d5826f8efcba848d");
    ]

let%test "the header fields of Lora Italic" =
  let data = font "Lora-Italic" in
  let eot = Result.get_ok (of_font data) in
  let le32 k = Int32.to_int (String.get_int32_le eot k) in
  le32 0 = String.length eot
  && le32 4 = String.length data
  && le32 8 = 0x00020001
  && le32 12 = 0
  && eot.[27] = '\001'
  && le32 28 = 400
  && String.get_uint16_le eot 34 = 0x504C
  && String.sub eot 84 8 = utf16le "Lora"
  && Lfm_base.Text.contains eot (utf16le "Lora Italic")

let%test "data that is no font is an error" =
  Result.is_error (of_font "not a font at all") && Result.is_error (of_font "")

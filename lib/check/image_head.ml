(* Headers by the formats' specifications: PNG's IHDR, GIF's screen descriptor, WebP's VP8, VP8L
   and VP8X chunks, JPEG's first start-of-frame marker. *)
type format = Png | Jpeg | Gif | Webp | Svg

let name = function Png -> "png" | Jpeg -> "jpeg" | Gif -> "gif" | Webp -> "webp" | Svg -> "svg"

type t = { format : format; size : (int * int) option }

let byte b k = Char.code b.[k]
let be16 b k = (byte b k lsl 8) lor byte b (k + 1)
let be32 b k = (be16 b k lsl 16) lor be16 b (k + 2)
let le16 b k = byte b k lor (byte b (k + 1) lsl 8)
let le24 b k = le16 b k lor (byte b (k + 2) lsl 16)
let starts b s = String.length b >= String.length s && String.sub b 0 (String.length s) = s

let jpeg_size b =
  let n = String.length b in
  let rec scan k steps =
    if steps > 10_000 || k + 9 >= n || byte b k <> 0xFF then None
    else
      let m = byte b (k + 1) in
      if m = 0xFF then scan (k + 1) (steps + 1)
      else if m = 0xD8 || m = 0x01 || (m >= 0xD0 && m <= 0xD7) then scan (k + 2) (steps + 1)
      else
        let len = be16 b (k + 2) in
        if len < 2 then None
        else if (m >= 0xC0 && m <= 0xCF) && m <> 0xC4 && m <> 0xC8 && m <> 0xCC then
          Some (be16 b (k + 7), be16 b (k + 5))
        else scan (k + 2 + len) (steps + 1)
  in
  scan 2 0

let webp_size b =
  let n = String.length b in
  if n < 30 then None
  else
    match String.sub b 12 4 with
    | "VP8 " when n >= 30 && byte b 23 = 0x9d && byte b 24 = 0x01 && byte b 25 = 0x2a ->
        Some (le16 b 26 land 0x3fff, le16 b 28 land 0x3fff)
    | "VP8L" when n >= 25 && byte b 20 = 0x2f ->
        let bits = byte b 21 lor (byte b 22 lsl 8) lor (byte b 23 lsl 16) lor (byte b 24 lsl 24) in
        Some ((bits land 0x3fff) + 1, ((bits lsr 14) land 0x3fff) + 1)
    | "VP8X" when n >= 30 -> Some (le24 b 24 + 1, le24 b 27 + 1)
    | _ -> None

let read b =
  let n = String.length b in
  if starts b "\x89PNG\r\n\x1a\n" then
    Some
      {
        format = Png;
        size = (if n >= 24 && String.sub b 12 4 = "IHDR" then Some (be32 b 16, be32 b 20) else None);
      }
  else if starts b "\xff\xd8\xff" then Some { format = Jpeg; size = jpeg_size b }
  else if starts b "GIF87a" || starts b "GIF89a" then
    Some { format = Gif; size = (if n >= 10 then Some (le16 b 6, le16 b 8) else None) }
  else if n >= 12 && starts b "RIFF" && String.sub b 8 4 = "WEBP" then
    Some { format = Webp; size = webp_size b }
  else
    let head = String.lowercase_ascii (String.sub b 0 (min n 512)) in
    if Lfm_base.Text.contains head "<svg" then Some { format = Svg; size = None } else None

let%test "formats and sizes from headers" =
  let png =
    "\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x01\x90\x00\x00\x01\x90" ^ String.make 8 '\000'
  in
  let gif = "GIF89a\x90\x01\x2c\x01" ^ String.make 4 '\000' in
  let webpx = "RIFF\x00\x00\x00\x00WEBPVP8X" ^ String.make 8 '\000' ^ "\xaf\x04\x00\x75\x02\x00" in
  read png = Some { format = Png; size = Some (400, 400) }
  && read gif = Some { format = Gif; size = Some (400, 300) }
  && read webpx = Some { format = Webp; size = Some (1200, 630) }
  && (match read "<?xml version=\"1.0\"?><svg xmlns=\"http://www.w3.org/2000/svg\"/>" with
    | Some { format = Svg; _ } -> true
    | _ -> false)
  && read "hello" = None

let%prop "any bytes: an answer, never an exception [budget 200ms: random files]" =
 fun (s : string) ->
  List.iter
    (fun h -> ignore (read (h ^ s)))
    [
      "\x89PNG\r\n\x1a\n";
      "\xff\xd8\xff";
      "GIF89a";
      "RIFF\x00\x00\x00\x00WEBPVP8 ";
      "RIFF\x00\x00\x00\x00WEBPVP8L";
      "RIFF\x00\x00\x00\x00WEBPVP8X";
    ];
  true

(* Provenance from an image's metadata (rewrite/defaults.md 3). The container is walked by its
   segment and chunk headers; only the segments that can hold provenance are read, each bounded, and
   image data is skipped by position. Every read goes through [at], so the same walk serves a file
   on disk (seeking) and bytes in memory. *)
open Lfm_base

type t = Photo | Generated of string | Unknown

(* What the walk collects, by where provenance is written. *)
type found = {
  mutable c2pa : string list;  (** Manifest stores (JUMBF), in order. *)
  mutable xmp : string list;  (** XMP packets. *)
  mutable software : (string * string) list;  (** A tool's name and the field that named it. *)
  mutable texts : (string * string) list;  (** PNG text chunks: keyword and text. *)
}

(* One metadata block at most this large, and this much read in all: a C2PA store with its
   thumbnails is a few hundred KB; anything larger is not metadata worth a compile's time. *)
let max_block = 8 lsl 20
let max_read = 32 lsl 20
let max_steps = 100_000
let byte s k = Char.code (String.unsafe_get s k)
let be16 s k = (byte s k lsl 8) lor byte s (k + 1)
let be32 s k = (be16 s k lsl 16) lor be16 s (k + 2)
let le16 s k = byte s k lor (byte s (k + 1) lsl 8)
let le32 s k = le16 s k lor (le16 s (k + 2) lsl 16)
let starts s p = String.starts_with ~prefix:p s
let drop n s = if String.length s <= n then "" else String.sub s n (String.length s - n)

(* ── Where a tool names itself ── *)

(* Generators, as their makers spell them, matched case-insensitively as whole words. *)
let generators =
  [
    ("dall-e", "DALL-E");
    ("dall\xc2\xb7e", "DALL-E");
    ("dalle", "DALL-E");
    ("midjourney", "Midjourney");
    ("firefly", "Adobe Firefly");
    ("imagen", "Imagen");
    ("ideogram", "Ideogram");
    ("flux", "Flux");
    ("stable diffusion", "Stable Diffusion");
    ("stablediffusion", "Stable Diffusion");
    ("sdxl", "Stable Diffusion");
    ("novelai", "NovelAI");
    ("leonardo.ai", "Leonardo");
    ("comfyui", "ComfyUI");
    ("automatic1111", "AUTOMATIC1111");
    ("invokeai", "InvokeAI");
    ("fooocus", "Fooocus");
    ("chatgpt", "ChatGPT");
    ("gpt-4o", "GPT-4o");
    ("gpt-image", "GPT Image");
    ("openai", "OpenAI");
    ("gemini", "Gemini");
    ("bing image creator", "Bing Image Creator");
    ("recraft", "Recraft");
    ("seedream", "Seedream");
  ]

let word_char c = match c with 'a' .. 'z' | '0' .. '9' -> true | _ -> false

let generator value =
  let v = String.lowercase_ascii value in
  let n = String.length v in
  List.find_map
    (fun (needle, name) ->
      let m = String.length needle in
      let rec from k =
        match Text.find ~from:k v needle with
        | None -> None
        | Some j ->
            let before = j = 0 || not (word_char v.[j - 1]) in
            let after = j + m >= n || not (word_char v.[j + m]) in
            if before && after then Some name else from (j + 1)
      in
      from 0)
    generators

(* The values of an XMP property ([xmp:CreatorTool], [tiff:Software]) in either of its forms: an
   attribute [prefix:Name="v"] or an element [<prefix:Name>v</prefix:Name>]. *)
let xmp_values xmp name =
  let n = String.length xmp in
  let key = ":" ^ name in
  let rec from k acc =
    match Text.find ~from:k xmp key with
    | None -> List.rev acc
    | Some j -> (
        let e = j + String.length key in
        let upto c start =
          match String.index_from_opt xmp start c with
          | Some stop when stop - start <= 4096 -> Some (String.sub xmp start (stop - start))
          | _ -> None
        in
        let v =
          if e + 1 < n && xmp.[e] = '=' && (xmp.[e + 1] = '"' || xmp.[e + 1] = '\'') then
            upto xmp.[e + 1] (e + 2)
          else if e < n && xmp.[e] = '>' then upto '<' (e + 1)
          else None
        in
        match v with Some v -> from (e + 1) (v :: acc) | None -> from (e + 1) acc)
  in
  from 0 []

(* EXIF's Software (IFD0 tag 0x0131), from a TIFF block. *)
let exif_software t =
  let n = String.length t in
  if n < 8 then None
  else
    let le = match String.sub t 0 2 with "II" -> Some true | "MM" -> Some false | _ -> None in
    Option.bind le (fun le ->
        let u16 k = if k + 2 > n then None else Some (if le then le16 t k else be16 t k) in
        let u32 k = if k + 4 > n then None else Some (if le then le32 t k else be32 t k) in
        Option.bind (u32 4) (fun ifd ->
            Option.bind (u16 ifd) (fun count ->
                let rec entry i =
                  if i >= min count 512 then None
                  else
                    let e = ifd + 2 + (12 * i) in
                    match (u16 e, u16 (e + 2), u32 (e + 4)) with
                    | Some 0x0131, Some 2, Some len when len > 0 && len <= 4096 ->
                        let off = if len <= 4 then Some (e + 8) else u32 (e + 8) in
                        Option.bind off (fun off ->
                            if off + len > n then None
                            else
                              let s = String.sub t off len in
                              Some
                                (match String.index_opt s '\000' with
                                | Some z -> String.sub s 0 z
                                | None -> s))
                    | Some _, _, _ -> entry (i + 1)
                    | None, _, _ -> None
                in
                entry 0)))

(* ── The containers ── *)

type reader = { size : int; at : int -> int -> string; mutable budget : int }

(* A block of [len] bytes at [pos], when it is all there and within the budgets. *)
let block r pos len =
  if len < 0 || len > max_block || len > r.budget || pos < 0 || pos + len > r.size then None
  else
    let s = r.at pos len in
    r.budget <- r.budget - len;
    if String.length s = len then Some s else None

let add_exif f t =
  Option.iter (fun s -> f.software <- (s, "EXIF Software") :: f.software) (exif_software t)

(* JPEG: the markers before the scan. APP1 holds EXIF or XMP (extended XMP too); APP11 holds JUMBF,
   C2PA's boxes, split over segments that each repeat the box header. *)
let jpeg r f =
  let rec walk pos steps =
    if steps < max_steps && pos + 4 <= r.size then
      match block r pos 2 with
      | None -> ()
      | Some m when byte m 0 <> 0xFF -> ()
      | Some m -> (
          let code = byte m 1 in
          if code = 0xFF then walk (pos + 1) (steps + 1)
          else if code = 0xD8 || code = 0x01 || (code >= 0xD0 && code <= 0xD7) then
            walk (pos + 2) (steps + 1)
          else if code = 0xDA || code = 0xD9 then ()
          else
            match block r (pos + 2) 2 with
            | None -> ()
            | Some l ->
                let len = be16 l 0 - 2 in
                if len < 0 then ()
                else begin
                  (if code = 0xE1 || code = 0xEB then
                     match block r (pos + 4) len with
                     | None -> ()
                     | Some seg when code = 0xE1 ->
                         if starts seg "Exif\000\000" then add_exif f (drop 6 seg)
                         else if starts seg "http://ns.adobe.com/" then f.xmp <- seg :: f.xmp
                     | Some seg ->
                         if starts seg "JP" && String.length seg >= 16 then
                           (* JP, the box instance, the sequence number; a continuation repeats
                              the box's LBox and TBox (and XLBox when LBox is 1). *)
                           let seq = be32 seg 4 in
                           let rest = drop 8 seg in
                           let rest =
                             if seq <= 1 then rest
                             else if be32 rest 0 = 1 then drop 16 rest
                             else drop 8 rest
                           in
                           f.c2pa <- rest :: f.c2pa);
                  walk (pos + 4 + len) (steps + 1)
                end)
  in
  walk 2 0;
  (* Segments were collected last first; a split store reads in order. *)
  f.c2pa <- [ String.concat "" (List.rev f.c2pa) ]

(* A PNG text chunk's keyword and text: tEXt as it is, zTXt and a compressed iTXt inflated. *)
let inflate z =
  if String.length z < 2 then None else Result.to_option (Zip.inflate ~limit:max_block (drop 2 z))

let png_text kind data =
  match String.index_opt data '\000' with
  | None -> None
  | Some z -> (
      let key = String.sub data 0 z and rest = drop (z + 1) data in
      match kind with
      | "tEXt" -> Some (key, rest)
      | "zTXt" -> Option.map (fun t -> (key, t)) (inflate (drop 1 rest))
      | _ -> (
          if
            (* iTXt: compression flag, method, language\0, translated keyword\0, text. *)
            String.length rest < 2
          then None
          else
            let compressed = byte rest 0 = 1 in
            let rest = drop 2 rest in
            match String.index_opt rest '\000' with
            | None -> None
            | Some a -> (
                let rest = drop (a + 1) rest in
                match String.index_opt rest '\000' with
                | None -> None
                | Some b ->
                    let text = drop (b + 1) rest in
                    if compressed then Option.map (fun t -> (key, t)) (inflate text)
                    else Some (key, text))))

let png r f =
  let rec walk pos steps =
    if steps < max_steps && pos + 8 <= r.size then
      match block r pos 8 with
      | None -> ()
      | Some h ->
          let len = be32 h 0 and kind = String.sub h 4 4 in
          if kind = "IEND" then ()
          else begin
            (match kind with
            | "tEXt" | "zTXt" | "iTXt" -> (
                match Option.bind (block r (pos + 8) len) (png_text kind) with
                | Some ("XML:com.adobe.xmp", x) -> f.xmp <- x :: f.xmp
                | Some kt -> f.texts <- kt :: f.texts
                | None -> ())
            | "caBX" -> Option.iter (fun b -> f.c2pa <- b :: f.c2pa) (block r (pos + 8) len)
            | "eXIf" -> Option.iter (add_exif f) (block r (pos + 8) len)
            | _ -> ());
            walk (pos + 12 + len) (steps + 1)
          end
  in
  walk 8 0

let webp r f =
  let rec walk pos steps =
    if steps < max_steps && pos + 8 <= r.size then
      match block r pos 8 with
      | None -> ()
      | Some h ->
          let kind = String.sub h 0 4 and len = le32 h 4 in
          (match kind with
          | "XMP " -> Option.iter (fun x -> f.xmp <- x :: f.xmp) (block r (pos + 8) len)
          | "C2PA" -> Option.iter (fun b -> f.c2pa <- b :: f.c2pa) (block r (pos + 8) len)
          | "EXIF" ->
              Option.iter
                (fun e -> add_exif f (if starts e "Exif\000\000" then drop 6 e else e))
                (block r (pos + 8) len)
          | _ -> ());
          walk (pos + 8 + len + (len land 1)) (steps + 1)
  in
  walk 12 0

(* ── What the metadata says ── *)

let source_types = [ "compositeWithTrainedAlgorithmicMedia"; "trainedAlgorithmicMedia" ]

(* Digital source types of a capture: a camera, a phone's computational photo, film, a scan. *)
let captured =
  List.map
    (fun v -> "digitalsourcetype/" ^ v)
    [
      "digitalCapture";
      "computationalCapture";
      "negativeFilm";
      "positiveFilm";
      "print";
      "minorHumanEdits";
    ]

let verdict f =
  let says_type where blobs =
    List.find_map
      (fun ty ->
        if List.exists (fun b -> Text.contains b ty) blobs then Some (where ^ ": " ^ ty) else None)
      source_types
  in
  let tool =
    List.find_map
      (fun (v, field) -> Option.map (fun g -> field ^ ": " ^ g) (generator v))
      (List.rev f.software
      @ List.concat_map
          (fun x ->
            List.map (fun v -> (v, "XMP CreatorTool")) (xmp_values x "CreatorTool")
            @ List.map (fun v -> (v, "XMP Software")) (xmp_values x "Software"))
          f.xmp
      @ List.filter_map
          (fun (k, v) -> if k = "Software" || k = "Source" then Some (v, "PNG " ^ k) else None)
          f.texts)
  in
  (* Workflow texts only generators write. *)
  let signature =
    List.find_map
      (fun (k, v) ->
        match k with
        | "parameters" when Text.contains v "Steps: " && Text.contains v "Sampler: " ->
            Some "PNG parameters of Stable Diffusion"
        | ("prompt" | "workflow")
          when Text.contains v "\"class_type\"" || Text.contains v "\"nodes\"" ->
            Some "PNG workflow of ComfyUI"
        | "invokeai_metadata" | "sd-metadata" | "Dream" -> Some "PNG metadata of InvokeAI"
        | _ -> None)
      (List.rev f.texts)
  in
  match
    List.find_map Fun.id
      [ says_type "C2PA manifest" f.c2pa; says_type "XMP DigitalSourceType" f.xmp; signature; tool ]
  with
  | Some what -> Generated what
  | None ->
      if List.exists (fun b -> List.exists (Text.contains b) captured) (f.c2pa @ f.xmp) then Photo
      else Unknown

let read ~size at =
  let r = { size; at; budget = max_read } in
  let f = { c2pa = []; xmp = []; software = []; texts = [] } in
  let head = r.at 0 (min size 16) in
  let n = String.length head in
  if starts head "\x89PNG\r\n\x1a\n" then png r f
  else if n >= 3 && starts head "\xff\xd8\xff" then jpeg r f
  else if n >= 12 && starts head "RIFF" && String.sub head 8 4 = "WEBP" then webp r f;
  verdict f

let of_string s =
  let n = String.length s in
  read ~size:n (fun pos len ->
      if pos >= n || pos < 0 then "" else String.sub s pos (min len (n - pos)))

let of_file path =
  match open_in_bin path with
  | exception Sys_error _ -> Unknown
  | ic ->
      Fun.protect
        ~finally:(fun () -> close_in_noerr ic)
        (fun () ->
          match in_channel_length ic with
          | exception Sys_error _ -> Unknown
          | size ->
              read ~size (fun pos len ->
                  try
                    seek_in ic pos;
                    let b = Bytes.create (max 0 (min len (size - pos))) in
                    really_input ic b 0 (Bytes.length b);
                    Bytes.unsafe_to_string b
                  with Sys_error _ | End_of_file | Invalid_argument _ -> ""))

let of_data_url u =
  match (String.index_opt u ',', Text.find u ";base64,") with
  | Some comma, Some b when String.starts_with ~prefix:"data:image/" u && b + 7 = comma ->
      Option.fold ~none:Unknown ~some:of_string
        (Base64.decode (String.sub u (comma + 1) (String.length u - comma - 1)))
  | _ -> Unknown

let clean s = String.map (function '\t' | '\n' | '\r' -> ' ' | c -> c) s

let to_string = function
  | Photo -> "photo"
  | Unknown -> "unknown"
  | Generated what -> "generated:" ^ clean what

let parse = function
  | "photo" -> Some Photo
  | "unknown" -> Some Unknown
  | s -> Option.map (fun w -> Generated w) (Text.drop_prefix ~prefix:"generated:" s)

(* ── Tests: each container's places, the nearest quiet cases, and stitched input ── *)

let%fixture u32be n = String.init 4 (fun k -> Char.chr ((n lsr (8 * (3 - k))) land 0xff))
let%fixture u32le n = String.init 4 (fun k -> Char.chr ((n lsr (8 * k)) land 0xff))

let%fixture chunk kind data =
  (* The CRC is not checked here, so any four bytes do. *)
  u32be (String.length data) ^ kind ^ data ^ "\000\000\000\000"

let%fixture png_of chunks =
  "\x89PNG\r\n\x1a\n"
  ^ chunk "IHDR" (u32be 4 ^ u32be 3 ^ "\008\002\000\000\000")
  ^ String.concat "" chunks
  ^ chunk "IDAT" (String.make 40 'x')
  ^ chunk "IEND" ""

let%fixture segment code body =
  let n = String.length body + 2 in
  "\xff"
  ^ String.make 1 (Char.chr code)
  ^ String.make 1 (Char.chr (n lsr 8))
  ^ String.make 1 (Char.chr (n land 0xff))
  ^ body

let%fixture jpeg_of segs =
  "\xff\xd8" ^ String.concat "" segs
  ^ segment 0xC0 "\008\000\003\000\004\003\001\017\000"
  ^ "\xff\xda\000\002" ^ String.make 30 'x' ^ "\xff\xd9"

let%fixture webp_of chunks =
  let body =
    "WEBP"
    ^ String.concat ""
        (List.map
           (fun (k, d) ->
             k ^ u32le (String.length d) ^ d ^ if String.length d land 1 = 1 then "\000" else "")
           (("VP8X", String.make 10 '\000') :: chunks))
  in
  "RIFF" ^ u32le (String.length body) ^ body

let%fixture xmp dst =
  Printf.sprintf
    {|<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF><rdf:Description Iptc4xmpExt:DigitalSourceType="http://cv.iptc.org/newscodes/digitalsourcetype/%s"/></rdf:RDF></x:xmpmeta>|}
    dst

let%fixture itxt key text = chunk "iTXt" (key ^ "\000\000\000\000\000" ^ text)
let%fixture text key t = chunk "tEXt" (key ^ "\000" ^ t)

let%test "C2PA and the XMP digital source type say generated in each container" =
  of_string (png_of [ itxt "XML:com.adobe.xmp" (xmp "trainedAlgorithmicMedia") ])
  = Generated "XMP DigitalSourceType: trainedAlgorithmicMedia"
  && of_string
       (png_of [ chunk "caBX" "jumb....c2pa.actions digitalsourcetype/trainedAlgorithmicMedia" ])
     = Generated "C2PA manifest: trainedAlgorithmicMedia"
  && of_string
       (jpeg_of
          [
            segment 0xE1
              ("http://ns.adobe.com/xap/1.0/\000" ^ xmp "compositeWithTrainedAlgorithmicMedia");
          ])
     = Generated "XMP DigitalSourceType: compositeWithTrainedAlgorithmicMedia"
  && of_string (webp_of [ ("XMP ", xmp "trainedAlgorithmicMedia") ])
     = Generated "XMP DigitalSourceType: trainedAlgorithmicMedia"
  && of_string (webp_of [ ("C2PA", "manifest compositeWithTrainedAlgorithmicMedia") ])
     = Generated "C2PA manifest: compositeWithTrainedAlgorithmicMedia"

let%test "a C2PA store split over JPEG APP11 segments is read whole" =
  let store = "jumbc2pa......digitalsourcetype/trainedAlgorithmicMedia" in
  let a = String.sub store 0 30 and b = String.sub store 30 (String.length store - 30) in
  let seg seq body = segment 0xEB ("JP\000\001" ^ u32be seq ^ body) in
  of_string (jpeg_of [ seg 1 a; seg 2 ("\000\000\000\099jumb" ^ b) ])
  = Generated "C2PA manifest: trainedAlgorithmicMedia"

let%test "generator signatures: Stable Diffusion's parameters, ComfyUI, Software and CreatorTool" =
  of_string (png_of [ text "parameters" "a fox\nSteps: 30, Sampler: Euler a, CFG scale: 7" ])
  = Generated "PNG parameters of Stable Diffusion"
  && of_string (png_of [ text "prompt" {|{"3":{"class_type":"KSampler"}}|} ])
     = Generated "PNG workflow of ComfyUI"
  && of_string (png_of [ text "Software" "NovelAI" ]) = Generated "PNG Software: NovelAI"
  && of_string
       (jpeg_of
          [
            segment 0xE1
              "http://ns.adobe.com/xap/1.0/\000<x><rdf:Description xmp:CreatorTool=\"Midjourney \
               v6\"/></x>";
          ])
     = Generated "XMP CreatorTool: Midjourney"
  &&
  let exif =
    "II*\000\008\000\000\000\001\000\049\001\002\000\014\000\000\000\026\000\000\000\000\000\000\000Adobe \
     Firefly\000"
  in
  of_string (jpeg_of [ segment 0xE1 ("Exif\000\000" ^ exif) ])
  = Generated "EXIF Software: Adobe Firefly"

let%test
    "a capture says photo; an editor, a parameters text without a sampler, words inside words and \
     no metadata say nothing" =
  of_string (jpeg_of [ segment 0xE1 ("http://ns.adobe.com/xap/1.0/\000" ^ xmp "digitalCapture") ])
  = Photo
  && of_string (png_of [ text "Software" "Adobe Photoshop 25.0" ]) = Unknown
  && of_string (png_of [ text "Software" "Fluxus Imagenomic Portraiture" ]) = Unknown
  && of_string (png_of [ text "parameters" "width=3" ]) = Unknown
  && of_string (png_of []) = Unknown
  && of_string (jpeg_of []) = Unknown
  && of_string "GIF89a" = Unknown
  && of_string "" = Unknown
  (* A generator's word anywhere else (a caption, a description) is not its signature. *)
  && of_string (png_of [ text "Description" "Not made with Midjourney" ]) = Unknown

let%test "compressed text chunks are inflated" =
  let z = "\x78\x01" ^ "\x01\x13\x00\xec\xff" ^ "Midjourney Software" ^ "\000\000\000\000" in
  of_string (png_of [ chunk "zTXt" ("Software\000\000" ^ z) ])
  = Generated "PNG Software: Midjourney"

let%test "an image inlined as a data: URL is read; any other URL is unknown" =
  let png = png_of [ text "Software" "Midjourney" ] in
  of_data_url ("data:image/png;base64," ^ Base64.encode png) = Generated "PNG Software: Midjourney"
  && of_data_url ("data:text/plain;base64," ^ Base64.encode png) = Unknown
  && of_data_url "https://x.dev/a.png" = Unknown
  && of_data_url "data:image/png;base64,***" = Unknown

let%test "the index form round-trips, on one line" =
  List.for_all
    (fun p -> parse (to_string p) = Some p)
    [ Photo; Unknown; Generated "C2PA manifest: trainedAlgorithmicMedia" ]
  && to_string (Generated "a\tb\nc") = "generated:a b c"

let%test "a file is read by seeking: image data is never read" =
  Lfm_testkit.with_temp_dir "lfm-provenance" @@ fun d ->
  let f = Filename.concat d "a.png" in
  let big = chunk "IDAT" (String.make 2_000_000 'x') in
  Fs.write_atomic f
    ("\x89PNG\r\n\x1a\n" ^ big
    ^ itxt "XML:com.adobe.xmp" (xmp "trainedAlgorithmicMedia")
    ^ chunk "IEND" "");
  of_file f = Generated "XMP DigitalSourceType: trainedAlgorithmicMedia"
  && of_file (Filename.concat d "missing.png") = Unknown

(* Fuzzed: containers stitched from real pieces, then cut, spliced and bit-flipped. The walk must
   finish without raising on anything, and a provenance chunk that survives intact is found. *)
let%fixture pieces () =
  [|
    text "parameters" "x\nSteps: 20, Sampler: DPM";
    itxt "XML:com.adobe.xmp" (xmp "trainedAlgorithmicMedia");
    chunk "caBX" "digitalsourcetype/digitalCapture";
    chunk "zTXt" "k\000\000\x78\x01garbage";
    chunk "iTXt" "k\000\001\000\000\000\x78";
    chunk "eXIf" "MM\000*\000\000\000\008\255\255";
    u32be 0x7fffffff ^ "IDAT";
    segment 0xE1 "Exif\000\000II*\000\255\255\255\255";
    segment 0xEB "JP\000\001\000\000\000\002\000\000\000\001";
    "\xff\xff\xff";
    "\xff\xe1\000\000";
    "RIFF\255\255\255\255WEBP";
    "XMP \255\255\255\127";
    "";
  |]

let%fixture stitched () =
  let open Fennec_hunt_prop.Gen in
  let pieces = pieces () in
  let piece = map (fun i -> pieces.(i)) (int_range 0 (Array.length pieces - 1)) in
  let body =
    map (String.concat "")
      (list_size (int_range 0 6) (oneof [ piece; string_size (int_range 0 8) ]))
  in
  let file =
    oneof
      [
        map (fun b -> png_of [ b ]) body;
        map (fun b -> jpeg_of [ b ]) body;
        map (fun b -> webp_of [ ("XMP ", b) ]) body;
        body;
      ]
  in
  map3
    (fun f cut flip ->
      let n = String.length f in
      let f = if n = 0 then f else String.sub f 0 (cut mod (n + 1)) in
      let n = String.length f in
      if n = 0 then f
      else String.mapi (fun k c -> if k = flip mod n then Char.chr (Char.code c lxor 0x5a) else c) f)
    file (int_range 0 4096) (int_range 0 4096)

let%prop "the walk never raises on stitched, cut and flipped input [budget 300ms: 600 images]" =
  Fennec_hunt_prop.forall ~count:600 ~print:String.escaped (stitched ()) (fun s ->
      match of_string s with Photo | Unknown | Generated _ -> true)

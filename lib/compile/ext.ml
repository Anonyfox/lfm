(* What a file's extension says: the image formats lfm encodes or ships, MIME types for data URLs,
   and a URL-safe stem for the names under _assets/. *)

let of_path f =
  let b = Filename.basename f in
  match String.rindex_opt b '.' with
  | Some i -> String.lowercase_ascii (String.sub b (i + 1) (String.length b - i - 1))
  | None -> ""

let raster f = match of_path f with "jpg" | "jpeg" | "png" | "webp" | "gif" -> true | _ -> false

let image f =
  raster f
  || match of_path f with "svg" | "avif" | "heic" | "tif" | "tiff" | "bmp" -> true | _ -> false

let svg f = of_path f = "svg"

let mime f =
  match of_path f with
  | "svg" -> "image/svg+xml"
  | "gif" -> "image/gif"
  | "png" -> "image/png"
  | "jpg" | "jpeg" -> "image/jpeg"
  | "webp" -> "image/webp"
  | "avif" -> "image/avif"
  | "ico" -> "image/x-icon"
  | "woff2" -> "font/woff2"
  | "woff" -> "font/woff"
  | "ttf" -> "font/ttf"
  | "otf" -> "font/otf"
  | _ -> "application/octet-stream"

let font f = match of_path f with "ttf" | "otf" | "ttc" -> true | _ -> false

let stem f =
  let b = Filename.remove_extension (Filename.basename f) in
  let buf = Buffer.create (String.length b) in
  let dash = ref false in
  String.iter
    (fun c ->
      match Char.lowercase_ascii c with
      | ('a' .. 'z' | '0' .. '9') as c ->
          if !dash && Buffer.length buf > 0 then Buffer.add_char buf '-';
          dash := false;
          Buffer.add_char buf c
      | _ -> dash := true)
    b;
  let s = Buffer.contents buf in
  let s = if String.length s > 40 then String.sub s 0 40 else s in
  if s = "" then "file" else s

(* An extension goes into a URL only as a real one: up to 10 letters and digits. Anything else
   ("a.final version") is part of the name, not a type, and is left out. *)
let suffix f =
  let e = of_path f in
  if
    e <> ""
    && String.length e <= 10
    && String.for_all (function 'a' .. 'z' | '0' .. '9' -> true | _ -> false) e
  then "." ^ e
  else ""

let%test "extensions, MIME types and stems" =
  of_path "a/B.JPG" = "jpg"
  && raster "x.webp" && image "x.avif"
  && (not (raster "x.svg"))
  && mime "f.woff2" = "font/woff2"
  && stem "Hero Photo (1).JPG" = "hero-photo-1"
  && stem "___.png" = "file"
  && suffix "Brochure.PDF" = ".pdf"
  && suffix "a.final version" = ""
  && suffix "notes" = ""
  && suffix "x.verylongextension" = ""

let styling f = List.mem (of_path f) [ "css"; "woff2"; "woff"; "ttf"; "otf" ]

(* What page scripts load or fetch: themselves and their data. *)
let scripted f =
  List.mem (of_path f) [ "js"; "mjs"; "cjs"; "json"; "txt"; "xml"; "csv"; "webmanifest" ]

let text f =
  List.mem (of_path f)
    [ "html"; "htm"; "js"; "mjs"; "cjs"; "css"; "json"; "svg"; "txt"; "xml"; "webmanifest" ]

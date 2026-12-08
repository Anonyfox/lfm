(* The dev server's HTTP (section 9), as pure functions of a request: what to answer for a path in
   the output, a /_dev/ path, or a request refused. Only GET and HEAD, and only for the host names
   of this machine, so a page on another site cannot reach it through DNS rebinding. *)
open Lfm_base

type request = { meth : string; target : string; host : string option }
type response = { status : int; headers : (string * string) list; body : string }

let reason = function
  | 200 -> "OK" | 301 -> "Moved Permanently" | 302 -> "Found" | 304 -> "Not Modified"
  | 400 -> "Bad Request" | 403 -> "Forbidden" | 404 -> "Not Found" | 405 -> "Method Not Allowed"
  | _ -> "Error"
[@@ocamlformat "disable"]

(* The request line and headers, as far as the server reads them. *)
let parse_head lines =
  match lines with
  | first :: rest -> (
      match String.split_on_char ' ' first with
      | [ meth; target; _version ] ->
          let host =
            List.find_map
              (fun l ->
                match String.index_opt l ':' with
                | Some i when String.lowercase_ascii (String.sub l 0 i) = "host" ->
                    Some (String.trim (String.sub l (i + 1) (String.length l - i - 1)))
                | _ -> None)
              rest
          in
          Some { meth; target; host }
      | _ -> None)
  | [] -> None

(* This machine's names, with the port the server listens on. *)
let local_host ~port h =
  let name =
    match String.rindex_opt h ':' with
    | Some i when String.length h > 0 && h.[0] <> '[' || (h.[0] = '[' && Text.contains h "]:") ->
        if String.sub h (i + 1) (String.length h - i - 1) = string_of_int port then Some (String.sub h 0 i) else None
    | _ -> Some h
  in
  match name with Some ("127.0.0.1" | "localhost" | "[::1]") -> true | _ -> false
[@@ocamlformat "disable"]

let mime path =
  match String.lowercase_ascii (Filename.extension path) with
  | ".html" | ".htm" -> "text/html; charset=utf-8"
  | ".css" -> "text/css; charset=utf-8"
  | ".js" | ".mjs" -> "text/javascript; charset=utf-8"
  | ".json" -> "application/json"
  | ".webmanifest" -> "application/manifest+json"
  | ".svg" -> "image/svg+xml"
  | ".png" -> "image/png"
  | ".jpg" | ".jpeg" -> "image/jpeg"
  | ".webp" -> "image/webp"
  | ".gif" -> "image/gif"
  | ".avif" -> "image/avif"
  | ".ico" -> "image/x-icon"
  | ".woff2" -> "font/woff2"
  | ".woff" -> "font/woff"
  | ".ttf" -> "font/ttf"
  | ".otf" -> "font/otf"
  | ".txt" -> "text/plain; charset=utf-8"
  | ".xml" -> "application/xml"
  | ".pdf" -> "application/pdf"
  | ".mp4" -> "video/mp4"
  | ".webm" -> "video/webm"
  | ".mp3" -> "audio/mpeg"
  | ".zip" -> "application/zip"
  | ".epub" -> "application/epub+zip"
  | _ -> "application/octet-stream"

let path_of target =
  let p =
    match String.index_opt target '?' with Some i -> String.sub target 0 i | None -> target
  in
  let p = match String.index_opt p '#' with Some i -> String.sub p 0 i | None -> p in
  Lfm_base.Href.percent_decode p

(* A query's parameters, decoded as a form: [?path=/a/&w=390] gives [path] and [w]. *)
let query target =
  match String.index_opt target '?' with
  | None -> []
  | Some i ->
      let q = String.sub target (i + 1) (String.length target - i - 1) in
      let q = match String.index_opt q '#' with Some j -> String.sub q 0 j | None -> q in
      List.filter_map
        (fun kv ->
          match String.index_opt kv '=' with
          | Some j -> (
              match
                ( Lfm_base.Href.form_decode (String.sub kv 0 j),
                  Lfm_base.Href.form_decode (String.sub kv (j + 1) (String.length kv - j - 1)) )
              with
              | Some k, Some v -> Some (k, v)
              | _ -> None)
          | None -> None)
        (String.split_on_char '&' q)

(* A value as a query parameter: every byte but the unreserved ones percent-encoded. *)
let encode s =
  let b = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      match c with
      | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '_' | '.' | '~' | '/' -> Buffer.add_char b c
      | c -> Buffer.add_string b (Printf.sprintf "%%%02X" (Char.code c)))
    s;
  Buffer.contents b

let%test "query parameters round-trip through encode" =
  query ("/x?path=" ^ encode "/über uns/" ^ "&w=390#f") = [ ("path", "/über uns/"); ("w", "390") ]
  && query "/x" = []

(* The file a path serves from the output, with the path it was found at: a folder serves its
   index.html; a path without its slash is redirected to it. Nothing outside the output. *)
type found = File of string | Redirect of string | Missing

let resolve ~output path =
  let segments = List.filter (( <> ) "") (String.split_on_char '/' path) in
  if List.exists (fun s -> s = ".." || s = "." || String.contains s '\000' || s.[0] = '.') segments then Missing
  else
    let file = List.fold_left Filename.concat output segments in
    match Unix.stat file with
    | { st_kind = S_REG; _ } -> File file
    | { st_kind = S_DIR; _ } ->
        if String.ends_with ~suffix:"/" path || path = "" then
          let index = Filename.concat file "index.html" in
          if Sys.file_exists index then File index else Missing
        else if Sys.file_exists (Filename.concat file "index.html") then Redirect (path ^ "/")
        else Missing
    | _ | (exception Unix.Unix_error _) -> Missing
[@@ocamlformat "disable"]

(* The client goes at the end of <body>, else at the end: served pages only, never the output. *)
let inject html snippet =
  match Text.find (String.lowercase_ascii html) "</body>" with
  | Some i -> String.sub html 0 i ^ snippet ^ String.sub html i (String.length html - i)
  | None -> html ^ snippet

let respond ?(headers = []) status body =
  { status; headers = ("Cache-Control", "no-store") :: headers; body }

let text status s = respond ~headers:[ ("Content-Type", "text/plain; charset=utf-8") ] status s

(* ── Tests ── *)

let%test "this machine's names only, at the server's port" =
  local_host ~port:8080 "127.0.0.1:8080"
  && local_host ~port:8080 "localhost:8080"
  && local_host ~port:8080 "[::1]:8080"
  && local_host ~port:8080 "localhost"
  && (not (local_host ~port:8080 "evil.com:8080"))
  && (not (local_host ~port:8080 "127.0.0.1:9999"))
  && not (local_host ~port:8080 "127.0.0.1.evil.com:8080")

let%test "paths resolve inside the output only: folders to index.html, a bare folder redirected" =
  Lfm_testkit.with_temp_dir "lfm-http" @@ fun d ->
  Fs.write_atomic (Filename.concat d "index.html") "home";
  Fs.write_atomic (Filename.concat d "a/index.html") "a";
  Fs.write_atomic (Filename.concat d "_assets/x.css") "x";
  resolve ~output:d "/" = File (Filename.concat d "index.html")
  && resolve ~output:d "/a/" = File (Filename.concat d "a/index.html")
  && resolve ~output:d "/a" = Redirect "/a/"
  && resolve ~output:d "/_assets/x.css" = File (Filename.concat d "_assets/x.css")
  && resolve ~output:d "/../etc/passwd" = Missing
  && resolve ~output:d "/.hidden" = Missing
  && resolve ~output:d "/nope/" = Missing
  && path_of "/a%20b/?q=1#x" = "/a b/"
  && inject "<html><body>x</BODY></html>" "S" = "<html><body>xS</BODY></html>"

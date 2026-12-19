(* native/rust/src/fetch.rs. *)
open Lfm_base
open Engine

type response = {
  url : string;
  final : string;
  status : int;
  content_type : string;
  robots : string list;
  body : (string, string) result;
}

let web url =
  let u = String.lowercase_ascii (String.trim url) in
  String.starts_with ~prefix:"http://" u || String.starts_with ~prefix:"https://" u

(* The URL after redirects, spelled as lfm's own URLs are, so it keys the same tables. *)
let spelled url = match Href.parse url with Ok h -> Href.href h | Error _ -> url

let get ~roots ?(per_file = 8 lsl 20) ?(timeout = 15.) urls =
  if urls = [] then []
  else
    let failed why =
      List.map
        (fun url ->
          { url; final = ""; status = 0; content_type = ""; robots = []; body = Error why })
        urls
    in
    let w = Frame.writer () in
    let request =
      Frame.encode w
        (`Assoc
           [
             ("urls", `List (List.map (fun u -> `String u) urls));
             ("per_file", `Int per_file);
             ("timeout", `Float timeout);
             (* A plain-HTTP URL may redirect to HTTPS: only a batch of no web URL at all needs none. *)
             ("roots_blob", Frame.blob w (if List.exists web urls then roots () else ""));
           ])
    in
    match
      call "the fetcher (rustls)" fetch_get request (fun v blob ->
          List.map
            (fun (url, f) ->
              {
                url;
                final = (match str "final" f with "" -> "" | u -> spelled u);
                status = int "status" f;
                content_type = str "content_type" f;
                robots =
                  List.map (function `String s -> s | _ -> malformed "robots") (list "robots" f);
                body =
                  (match opt_str "error" f with
                  | Some why -> Error why
                  | None -> Ok (blob f "body_blob"));
              })
            (paired "files" urls (list "files" v)))
    with
    | Ok files -> files
    | Error why -> failed why

(* ── Tests ── *)

let%test "a URL that is not http(s) is that file's error; an empty batch asks nothing" =
  let roots () = failwith "no web URL needs the roots" in
  get ~roots [] = []
  &&
  match get ~roots [ "ftp://x"; "not a url" ] with
  | [ { url = "ftp://x"; body = Error e; final = ""; status = 0; _ }; { body = Error _; _ } ] ->
      e = "ftp://x is not an http(s) URL"
  | _ -> false

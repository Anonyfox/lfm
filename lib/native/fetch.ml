(* net/http through native/go/fetch.go. *)
open Engine

type file = {
  url : string;
  final : string;
  status : int;
  content_type : string;
  robots : string list;
  body : (string, string) result;
}

let get ?(per_file = 8 lsl 20) ?(timeout_ms = 15_000) urls =
  if urls = [] then Ok []
  else
    let w = Frame.writer () in
    let request =
      Frame.encode w
        (`Assoc
           [
             ("urls", `List (List.map (fun u -> `String u) urls));
             ("per_file", `Int per_file);
             ("timeout_ms", `Int timeout_ms);
             ("user_agent", `String "lfm-check (+https://lfm.cash)");
           ])
    in
    call "the fetcher" fetch request (fun v blob ->
        let files =
          List.map
            (fun x ->
              {
                url = str "url" x;
                final = Option.value ~default:"" (opt_str "final" x);
                status = (match opt "status" x with Some (`Int n) -> n | _ -> 0);
                content_type = Option.value ~default:"" (opt_str "content_type" x);
                robots =
                  List.map (function `String s -> s | _ -> malformed "robots") (list "robots" x);
                body =
                  (match opt_str "error" x with
                  | Some e when e <> "" -> Error e
                  | _ -> Ok (blob x "body_blob"));
              })
            (list "files" v)
        in
        if List.length files <> List.length urls then malformed "another number of files than asked";
        files)

let%test
    "an unreachable address is that file's error, not the call's [budget 400ms: a refused \
     connection]" =
  match get ~timeout_ms:2000 [ "http://127.0.0.1:9/x"; "notaurl" ] with
  | Ok [ a; b ] -> Result.is_error a.body && Result.is_error b.body
  | _ -> false

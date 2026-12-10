open Lfm_base

let suffix host s = host = s || String.ends_with ~suffix:("." ^ s) host

let ipv4_public a =
  match List.map int_of_string_opt (String.split_on_char '.' a) with
  | [ Some x; Some y; Some _; Some _ ] ->
      not
        (x = 0 || x = 10 || x = 127
        || (x = 169 && y = 254)
        || (x = 172 && y >= 16 && y <= 31)
        || (x = 192 && y = 168)
        || x >= 224 || a = "255.255.255.255")
  | _ -> false

let ipv6_public a =
  (* The canonical form is lowercase and compressed; its first group decides the class. *)
  let first = match String.index_opt a ':' with Some i -> String.sub a 0 i | None -> a in
  let g = if first = "" then 0 else int_of_string ("0x" ^ first) in
  if String.starts_with ~prefix:"::ffff:" a && String.length a > 7 then
    (* An IPv4-mapped address: judged as the IPv4 address it holds. *)
    let rest = String.sub a 7 (String.length a - 7) in
    match String.split_on_char ':' rest with
    | [ hi; lo ] ->
        let hi = int_of_string ("0x" ^ hi) and lo = int_of_string ("0x" ^ lo) in
        ipv4_public (Printf.sprintf "%d.%d.%d.%d" (hi lsr 8) (hi land 255) (lo lsr 8) (lo land 255))
    | _ -> false
  else
    not
      (a = "::" || a = "::1"
      || g land 0xffc0 = 0xfe80
      || g land 0xff00 = 0xff00
      || g land 0xfe00 = 0xfc00)

let public s =
  (not (String.contains s '#'))
  &&
  match Href.parse s with
  | Error _ -> false
  | Ok u -> (
      (u.scheme = "http" || u.scheme = "https")
      && u.username = "" && u.password = ""
      &&
      match u.host with
      | Some (Href.Domain d) ->
          let d =
            if String.ends_with ~suffix:"." d then String.sub d 0 (String.length d - 1) else d
          in
          d <> "" && not (List.exists (suffix d) [ "localhost"; "local"; "invalid"; "test" ])
      | Some (Href.Ipv4 a) -> ipv4_public a
      | Some (Href.Ipv6 a) -> ipv6_public a
      | _ -> false)

let%test "public: the open web; not local names, private addresses, credentials or fragments" =
  List.for_all public
    [
      "https://x.dev/";
      "http://8.8.8.8/a";
      "https://[2001:4860::1]/";
      "https://shop.example.com:8443/p?q";
    ]
  && not
       (List.exists public
          [
            "https://localhost/";
            "http://a.local/";
            "https://x.test/";
            "http://10.0.0.1/";
            "http://192.168.1.1/";
            "http://172.20.0.1/";
            "http://127.0.0.1/";
            "http://[::1]/";
            "http://[fe80::1]/";
            "http://[fd00::1]/";
            "http://[::ffff:10.0.0.1]/";
            "https://u:p@x.dev/";
            "https://x.dev/#a";
            "/relative";
            "ftp://x.dev/";
            "mailto:a@x.dev";
          ])

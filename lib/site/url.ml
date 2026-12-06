(* The site's base URL, split once: everything that needs its origin or its path asks here. *)

let split base =
  let after_scheme = match Lfm_base.Text.find base "://" with Some i -> i + 3 | None -> 0 in
  match String.index_from_opt base after_scheme '/' with
  | Some i -> (String.sub base 0 i, String.sub base i (String.length base - i))
  | None -> (base, "")

let base_path base = snd (split base) ^ "/"
let absolute base u = if base = "" then u else fst (split base) ^ u
let at_host_root base = base <> "" && snd (split base) = ""

(* Percent-escapes in a path ("my%20photo.jpg") name the file on disk with the bytes they stand for. *)
let unpercent s =
  if not (String.contains s '%') then s
  else
    let b = Buffer.create (String.length s) in
    let n = String.length s in
    let hex c =
      match c with
      | '0' .. '9' -> Some (Char.code c - 48)
      | 'a' .. 'f' -> Some (Char.code c - 87)
      | 'A' .. 'F' -> Some (Char.code c - 55)
      | _ -> None
    in
    let rec go i =
      if i < n then
        if s.[i] = '%' && i + 2 < n then (
          match (hex s.[i + 1], hex s.[i + 2]) with
          | Some a, Some c ->
              Buffer.add_char b (Char.chr ((a * 16) + c));
              go (i + 3)
          | _ ->
              Buffer.add_char b '%';
              go (i + 1))
        else (
          Buffer.add_char b s.[i];
          go (i + 1))
    in
    go 0;
    Buffer.contents b

let%test "split" =
  split "https://x.dev" = ("https://x.dev", "")
  && split "https://x.dev/docs" = ("https://x.dev", "/docs")
  && split "" = ("", "")
  && base_path "https://x.dev/docs" = "/docs/"
  && base_path "https://x.dev" = "/"
  && absolute "https://x.dev/docs" "/docs/a.png" = "https://x.dev/docs/a.png"
  && absolute "" "/a.png" = "/a.png"
  && at_host_root "https://x.dev"
  && (not (at_host_root "https://x.dev/docs"))
  && unpercent "my%20photo.jpg" = "my photo.jpg"
  && unpercent "100%" = "100%"
  && unpercent "a%2" = "a%2"
  && unpercent "%zz%41" = "%zzA"
  && unpercent "%e2%82%ac" = "\xe2\x82\xac"

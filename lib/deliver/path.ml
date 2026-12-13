let min_length = 16

let valid p =
  let n = String.length p in
  let ok c = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') in
  n >= min_length
  && ok p.[0]
  && ok p.[n - 1]
  && String.for_all (fun c -> ok c || c = '-') p
  && not (Lfm_base.Text.contains p "--")

let readable p =
  let ok c = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') in
  let segment s =
    let n = String.length s in
    n >= 2
    && ok s.[0]
    && ok s.[n - 1]
    && String.for_all (fun c -> ok c || c = '-') s
    && not (Lfm_base.Text.contains s "--")
  in
  p <> "" && List.for_all segment (String.split_on_char '/' p)

let suggest ~page kind =
  match List.filter (( <> ) "") (String.split_on_char '/' page) with
  | [] -> "free-" ^ kind
  | segs -> List.nth segs (List.length segs - 1) ^ "-" ^ kind

let fresh () =
  let alphabet = "abcdefghijkmnpqrstuvwxyz23456789" in
  let bytes = In_channel.with_open_bin "/dev/urandom" (fun ic -> really_input_string ic 24) in
  String.map (fun c -> alphabet.[Char.code c mod String.length alphabet]) bytes

let%test "paths are long, plain and fresh ones valid and different" =
  valid "a1b2c3d4e5f6g7h8"
  && (not (valid "short-path"))
  && (not (valid "Upper-case-path-here"))
  && (not (valid "double--hyphen-path"))
  && (not (valid "-leading-hyphen-path"))
  && valid (fresh ())
  && fresh () <> fresh ()

let%test "a freebie's path is readable words, a folder deep at most as the site's" =
  readable "four-day-week-paper" && readable "downloads/paper"
  && (not (readable "Paper"))
  && (not (readable "a"))
  && (not (readable "x--y"))
  && (not (readable "/paper"))
  && (not (readable "paper/"))
  && suggest ~page:"/" "paper" = "free-paper"
  && suggest ~page:"/guides/sourdough" "book" = "sourdough-book"

(* Counts and places as lfm writes them, so the hook, the reports and the commands agree. *)

let plural n w = Printf.sprintf "%s %s%s" (Numbers.count n) w (if n = 1 then "" else "s")

(* Shorter for people, fewer tokens for agents; a folder reached through a link still counts. *)
let relative ?root file =
  let root = match root with Some r -> r | None -> Sys.getcwd () in
  let real = try Unix.realpath root with Unix.Unix_error _ -> root in
  let f =
    if Fs.is_under ~dir:root file then Fs.relative ~base:root file
    else if Fs.is_under ~dir:real file then Fs.relative ~base:real file
    else file
  in
  match Text.drop_prefix ~prefix:"./" f with Some r when r <> "" -> r | _ -> f

let where ?root ?line file =
  let f = relative ?root file in
  match line with Some l -> Printf.sprintf "%s:%d" f l | None -> f

let%test "plural, its count grouped as people read it" =
  plural 1 "error" = "1 error" && plural 0 "page" = "0 pages" && plural 1200 "word" = "1,200 words"

let%test "a place relative to its root, spelled through a link or not" =
  Lfm_testkit.with_temp_dir "lfm-human" @@ fun d ->
  let real = Filename.concat d "real" and link = Filename.concat d "link" in
  Fs.mkdir_p real;
  Unix.symlink real link;
  let real = Unix.realpath real in
  where ~root:link ~line:3 (Filename.concat real "a/page.html") = "a/page.html:3"
  && where ~root:real (Filename.concat link "x") = Filename.concat link "x"
  && where ~root:link (Filename.concat link "b.css") = "b.css"
  && relative ~root:real "./c" = "c"
  && relative ~root:real "/elsewhere/f" = "/elsewhere/f"

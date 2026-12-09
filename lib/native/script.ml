(* Pages as their scripts leave them, as HTML. *)
open Engine

let settle ?(paths = []) ~(files : Style.file list) ~after docs =
  if docs = [] then Ok []
  else
    let size =
      List.fold_left (fun n (_, (d : Paint.input)) -> n + String.length d.html) 0 docs
      + List.fold_left (fun n (f : Style.file) -> n + String.length f.data) 0 files
    in
    let w = Frame.writer ~size () in
    let request =
      Frame.encode w
        (`Assoc
           [
             ("paths", `List (List.map (fun p -> `String p) paths));
             ("after", `Int after);
             ( "files",
               `List
                 (List.map
                    (fun (f : Style.file) ->
                      `Assoc [ ("url", `String f.url); ("data_blob", Frame.blob w f.data) ])
                    files) );
             ( "docs",
               `List
                 (List.map
                    (fun (_, (d : Paint.input)) ->
                      `Assoc
                        [
                          ("html_blob", Frame.blob w d.html);
                          ("base", `String d.base);
                          ("width", `Int d.width);
                          ("height", `Int d.height);
                        ])
                    docs) );
           ])
    in
    call "the script engine" script_settle request (fun v blob ->
        paired "docs" docs (list "docs" v)
        |> List.map (fun ((k, _), x) ->
            ( k,
              match opt_str "error" x with
              | Some e -> Error e
              | None -> (
                  match req "scripted" x with
                  | `Bool true -> Ok (Some (blob x "html_blob"))
                  | _ -> Ok None) )))

(* ── Tests: through the real archive ── *)

let%test "a page as its scripts leave it: timers up to the time asked, the doctype kept" =
  let html =
    {|<!DOCTYPE html><html lang=en><body><p id=a>served</p><noscript><link rel=stylesheet href=x.css></noscript><script>
setTimeout(() => { document.getElementById('a').textContent = 'at 500'; }, 500);
setTimeout(() => { document.body.append(Object.assign(document.createElement('b'), { textContent: 'at 3000' })); }, 3000);
</script>|}
  in
  let at after =
    match
      settle ~files:[] ~after
        [ ((), { Paint.html; base = "https://x.dev/"; width = 390; height = 844 }) ]
    with
    | Ok [ ((), Ok (Some s)) ] -> s
    | _ -> failwith "settle"
  in
  let early = at 100 and late = at 4000 in
  String.starts_with ~prefix:"<!DOCTYPE html>\n<html" early
  && Lfm_base.Text.contains early ">served</p>"
  && Lfm_base.Text.contains late ">at 500</p>"
  && Lfm_base.Text.contains late "<b>at 3000</b>"
  && Lfm_base.Text.contains late "<noscript><link rel=stylesheet href=x.css></noscript>"
  && (not (Lfm_base.Text.contains early "<b>at 3000"))
  &&
  match
    settle ~files:[] ~after:100
      [ ((), { Paint.html = "<p>no scripts"; base = "https://x.dev/"; width = 390; height = 844 }) ]
  with
  | Ok [ ((), Ok None) ] -> true
  | _ -> false

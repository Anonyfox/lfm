let family = "\"lfm sans\""
let faces = [ ("Go-Regular", "400", "go-regular.ttf"); ("Go-Bold", "700", "go-bold.ttf") ]
let ttf key = match List.assoc_opt key Fonts_data.files with Some b -> b | None -> ""

let rule weight src =
  Printf.sprintf "@font-face{font-family:%s;font-weight:%s;font-style:normal;src:url(%s)}\n" family
    weight src

let linked_css = String.concat "" (List.map (fun (_, w, f) -> rule w ("fonts/" ^ f)) faces)

(* The faces at the paths [linked_css] names, for a printed guide's folder. *)
let paths = List.map (fun (k, _, f) -> ("fonts/" ^ f, ttf k)) faces

let files ~base =
  List.map (fun (k, _, f) -> { Lfm_native.Style.url = base ^ "fonts/" ^ f; data = ttf k }) faces

let%test "both faces are bundled and decode to TrueType" =
  List.for_all
    (fun (f : Lfm_native.Style.file) ->
      String.length f.data > 100_000 && String.sub f.data 0 4 = "\000\001\000\000")
    (files ~base:"https://lfm.invalid/")

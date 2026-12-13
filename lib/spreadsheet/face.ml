let family = "\"lfm sans\""
let faces = [ ("Go-Regular", "400", "go-regular.ttf"); ("Go-Bold", "700", "go-bold.ttf") ]
let b64 key = match List.assoc_opt key Fonts_data.files with Some b -> b | None -> ""

let rule weight src =
  Printf.sprintf "@font-face{font-family:%s;font-weight:%s;font-style:normal;src:url(%s)}\n" family
    weight src

let inline_css =
  lazy
    (String.concat "" (List.map (fun (k, w, _) -> rule w ("data:font/ttf;base64," ^ b64 k)) faces))

let linked_css = String.concat "" (List.map (fun (_, w, f) -> rule w ("fonts/" ^ f)) faces)

let files ~base =
  lazy
    (List.map
       (fun (k, _, f) ->
         {
           Lfm_native.Style.url = base ^ "fonts/" ^ f;
           data = Option.value (Lfm_base.Base64.decode (b64 k)) ~default:"";
         })
       faces)

let%test "both faces are bundled and decode to TrueType" =
  List.for_all
    (fun (f : Lfm_native.Style.file) ->
      String.length f.data > 100_000 && String.sub f.data 0 4 = "\000\001\000\000")
    (Lazy.force (files ~base:"https://lfm.invalid/"))

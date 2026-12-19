(* Image dimensions from the files lfm ships, where writing them changes nothing the page lays out. *)
open Lfm_base
module Html = Lfm_html.Html
module Dom = Lfm_check.Dom
module Styles = Lfm_check.Styles

type t = (int * (int * int)) list

let none = []
let count = List.length
let props = [ "width"; "height"; "min-width"; "max-width"; "min-height"; "max-height" ]
let offset = List.length Styles.names
let t_img = Lfm_check.Tag.v "img"

(* The page's images in order, templates left out, as Hints counts them. *)
let images d =
  List.filter
    (fun i -> Dom.is d i t_img && not (Dom.in_template d i))
    (List.init (Dom.length d) Fun.id)

(* The URL the image shows at 1x: the srcset candidate of density 1, else src. [None] when a width
   descriptor sizes it by [sizes] instead. *)
let one_x ~src srcset =
  let cands = Refs.candidates srcset in
  let density (_, d) =
    let d = String.lowercase_ascii (String.trim d) in
    if d = "" then Some 1.
    else if String.ends_with ~suffix:"x" d then
      float_of_string_opt (String.sub d 0 (String.length d - 1))
    else None
  in
  if List.exists (fun c -> density c = None) cands then None
  else
    match List.find_opt (fun c -> density c = Some 1.) cands with
    | Some (u, _) -> Some u
    | None -> Some src

let decide ?(held = []) ~shipped c =
  match Lfm_check.Ctx.styles c with
  | None -> none
  | Some doc ->
      let d = Lfm_check.Ctx.dom c in
      let base = Option.bind (Styles.base c) (fun b -> Result.to_option (Href.parse b)) in
      (* A file of the site itself: another origin's pixels are not lfm's to know. *)
      let resolve u =
        Option.bind base (fun (b : Href.t) ->
            match Href.parse ~base:b (String.trim u) with
            | Ok h when h.scheme = b.scheme && h.host = b.host && h.port = b.port ->
                Some (Href.href (Href.without_fragment h))
            | _ -> None)
      in
      let attr i n = Option.value ~default:"" (Dom.attr d i n) in
      let pixels i =
        let src = String.trim (attr i "src") in
        if src = "" || String.starts_with ~prefix:"data:" (String.lowercase_ascii src) then None
        else
          match Option.bind (Option.bind (one_x ~src (attr i "srcset")) resolve) shipped with
          | Some { Lfm_check.Page.pixels = Some (w, h); _ } when w > 0 && h > 0 -> Some (w, h)
          | _ -> None
      in
      (* Safe at one screen: CSS sets both axes, or neither, unconstrained, at exactly that size. *)
      let fits (w, h) i v =
        let get k = Lfm_native.Style.value doc ~variant:(Styles.variant_index v) i (offset + k) in
        let auto k = get k = "auto" and free_min k = get k = "auto" || get k = "0px" in
        match (auto 0, auto 1) with
        | false, false -> true
        | true, true ->
            free_min 2
            && get 3 = "none"
            && free_min 4
            && get 5 = "none"
            &&
            let _, _, bw, bh = Styles.box c v i in
            Float.abs (bw -. float w) < 0.5 && Float.abs (bh -. float h) < 0.5
        | _ -> false
      in
      List.concat
        (List.mapi
           (fun k i ->
             if List.mem k held || Dom.has d i "width" || Dom.has d i "height" then []
             else
               match pixels i with
               | None -> []
               | Some size -> (
                   match List.filter (fun v -> Styles.rendered c v i) Styles.all with
                   | [] -> []
                   | shown -> if List.for_all (fits size i) shown then [ (k, size) ] else []))
           (images d))

let rec unsized nodes =
  List.exists
    (function
      | Html.Element e when e.name = "template" -> false
      | Html.Element e when e.name = "img" ->
          not (Html.Attr.mem e.attrs "width" || Html.Attr.mem e.attrs "height")
      | Html.Element e -> unsized e.children
      | Html.Origin (_, l) -> unsized l
      | _ -> false)
    nodes

let apply t nodes =
  if t = none then nodes
  else
    let k = ref 0 in
    let rec go nodes =
      List.map
        (function
          | Html.Element e as n when e.name = "template" -> n
          | Html.Element e as n when e.name = "img" -> (
              let here = !k in
              incr k;
              match List.assoc_opt here t with
              | Some (w, h) ->
                  Html.with_attrs n
                    (e.attrs
                    |> Html.Attr.set "width" (string_of_int w)
                    |> Html.Attr.set "height" (string_of_int h))
              | None -> n)
          | Html.Element e as n -> Html.with_children n (go e.children)
          | Html.Origin (o, l) -> Html.origin o (go l)
          (* Counted, so the places after it stay aligned with the browser's; never written. *)
          | Html.Verbatim (_, l) as n ->
              ignore (go l);
              n
          | n -> n)
        nodes
    in
    go nodes

(* ── Tests ── *)

(* One transparent pixel: Blitz decodes a rendition and lays the image out at the natural size. *)
let%fixture pixel () =
  Option.get
    (Base64.decode
       "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=")

let%fixture sized ?(files = []) html =
  let shipped url =
    match List.assoc_opt url files with
    | Some px -> Some { Lfm_check.Page.bytes = 1000; pixels = px }
    | None -> None
  in
  match
    Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = html; charset = Some "utf-8" }) ]
  with
  | Ok [ ((), Ok d) ] -> (
      match
        Lfm_native.Style.compute
          ~files:
            (List.filter_map
               (fun (url, px) ->
                 Option.map
                   (fun (width, height) ->
                     { Lfm_native.Style.url; data = Served.preview ~width ~height (pixel ()) })
                   px)
               files)
          ~props:(Styles.names @ props)
          [ ((), { Lfm_native.Style.html; base = "https://x.dev/p/"; sheets = [] }) ]
      with
      | Ok [ ((), Ok st) ] ->
          let c =
            Lfm_check.Ctx.make
              (Lfm_check.Page.v ~styles:st ~shipped ~file:"p.html" ~bytes:html d.nodes)
          in
          let t = decide ~shipped c in
          (t, Html.to_string (apply t d.nodes))
      | _ -> failwith "styles")
  | _ -> failwith "parse"

let%test "sizes: an unsized local image gets its file's pixels" =
  let t, out =
    sized
      ~files:[ ("https://x.dev/p/a.png", Some (300, 200)) ]
      {|<!doctype html><html lang=en><body><img src=a.png alt=A>|}
  in
  t = [ (0, (300, 200)) ]
  && Text.contains out {|<img src="a.png" alt="A" width="300" height="200">|}

let%test "sizes: one dimension written, an SVG, a remote or embedded image stay as written" =
  let files =
    [
      ("https://x.dev/p/a.png", Some (300, 200));
      ("https://x.dev/p/b.svg", None);
      ("https://cdn.test/c.png", Some (300, 200));
    ]
  in
  let t, out =
    sized ~files
      {|<!doctype html><html lang=en><body><img src=a.png width=300><img src=a.png height=200><img src=b.svg><img src=https://cdn.test/c.png><img src="data:image/png;base64,AA=="><template><img src=a.png></template>|}
  in
  t = none && Text.contains out {|<img src="a.png" width="300"><img src="a.png" height="200">|}

let%test "sizes: CSS that sizes one axis alone, or constrains it, leaves it; both axes size it" =
  let files = [ ("https://x.dev/p/a.png", Some (300, 200)) ] in
  let page css =
    fst
      (sized ~files
         ("<!doctype html><html lang=en><head><style>" ^ css
        ^ "</style></head><body><img src=a.png>"))
  in
  page "img{width:100%}" = none
  && page "img{height:120px}" = none
  && page "img{max-width:100%}" = none
  && page "img{width:150px;height:100px}" = [ (0, (300, 200)) ]
  && page "img{display:block}" = [ (0, (300, 200)) ]

let%test "sizes: density candidates give the 1x size; width descriptors leave it to sizes" =
  let files =
    [ ("https://x.dev/p/a.png", Some (300, 200)); ("https://x.dev/p/a2.png", Some (600, 400)) ]
  in
  let t, _ =
    sized ~files
      {|<!doctype html><html lang=en><body><img src=a.png srcset="a.png 1x, a2.png 2x"><img src=a.png srcset="a2.png 2x"><img src=a.png srcset="a.png 300w, a2.png 600w">|}
  in
  t = [ (0, (300, 200)); (1, (300, 200)) ]

let%test "unsized: an image with neither attribute, outside templates" =
  let el name attrs kids = Html.with_children (Html.element name attrs) kids in
  let img attrs = Html.element "img" (("src", "a.png") :: attrs) in
  unsized [ el "p" [] [ img [] ] ]
  && (not (unsized [ img [ ("height", "2") ]; el "template" [] [ img [] ] ]))
  && not (unsized [ el "p" [] [] ])

let%test "a raw region's images are counted past and never sized" =
  let img src = Html.el "img" ~attrs:[ ("src", Some src) ] [] in
  let tree = [ img "a"; Html.verbatim "<img src=b>" [ img "b" ]; img "c" ] in
  Html.held "img" tree = [ 1 ]
  && Html.to_string (apply [ (1, (5, 5)); (2, (7, 8)) ] tree)
     = "<img src=\"a\"><img src=b><img src=\"c\" width=\"7\" height=\"8\">"

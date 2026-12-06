(* Favicons from one source (6.2): the pure parts. Which files a source yields, the web manifest, the
   link tags a page gets, and the identicon used when no icon is given. *)
module H = Lfm_tmpl.Html

(* The set one icon source yields. The apple-touch icon is opaque (iOS fills transparency with
   black); the maskable icon keeps its content inside the safe zone on an opaque square. *)
type size = Ico of int | Png of int | Apple of int | Maskable of int

let set = [ Ico 32; Apple 180; Png 192; Png 512; Maskable 512 ]
let px = function Ico n | Png n | Apple n | Maskable n -> n

let label = function
  | Ico n -> Printf.sprintf "ico%d" n
  | Png n -> Printf.sprintf "png%d" n
  | Apple n -> Printf.sprintf "apple%d" n
  | Maskable n -> Printf.sprintf "maskable%d" n

(* A 5×5 mirrored grid in one colour on a light square, from a seed (the site's URL): distinct per
   site, never an invented brand. *)
let identicon seed =
  let h = Digest.string seed in
  let byte i = Char.code h.[i mod 16] in
  let colour =
    Printf.sprintf "#%02x%02x%02x"
      (32 + (byte 0 mod 128))
      (32 + (byte 1 mod 128))
      (32 + (byte 2 mod 128))
  in
  let cells = Buffer.create 512 in
  for row = 0 to 4 do
    for col = 0 to 4 do
      let c = if col > 2 then 4 - col else col in
      if byte (3 + (row * 3) + c) land 1 = 1 then
        Buffer.add_string cells
          (Printf.sprintf "<rect x=\"%d\" y=\"%d\" width=\"12\" height=\"12\"/>"
             (18 + (col * 12))
             (18 + (row * 12)))
    done
  done;
  Printf.sprintf
    "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 96 96\" width=\"96\" \
     height=\"96\"><rect width=\"96\" height=\"96\" rx=\"16\" fill=\"#f5f5f5\"/><g \
     fill=\"%s\">%s</g></svg>"
    colour (Buffer.contents cells)

(* The web manifest: the site's name and its icons. *)
let manifest ~name ~icons =
  Lfm_base.Json.to_string
    (`Assoc
       [
         ("name", `String name);
         ( "icons",
           `List
             (List.map
                (fun (src, n, maskable) ->
                  `Assoc
                    ([
                       ("src", `String src);
                       ("sizes", `String (Printf.sprintf "%dx%d" n n));
                       ("type", `String "image/png");
                     ]
                    @ if maskable then [ ("purpose", `String "maskable") ] else []))
                icons) );
       ])

let link attrs =
  H.Element
    {
      name = "link";
      attrs = List.map (fun (k, v) -> (k, Some (H.escape_text v))) attrs;
      children = [];
      self_closing = false;
    }

(* What a page's head already declares, by rel token. *)
let declared html =
  let found = Hashtbl.create 4 in
  let rec go = function
    | [] -> ()
    | H.Element { name = "link"; attrs; _ } :: rest ->
        (match Refs.attr attrs "rel" with
        | Some r ->
            List.iter
              (fun t -> if t <> "" then Hashtbl.replace found (String.lowercase_ascii t) ())
              (String.split_on_char ' ' r)
        | None -> ());
        go rest
    | H.Element { children; _ } :: rest ->
        go children;
        go rest
    | _ :: rest -> go rest
  in
  go html;
  fun rel -> Hashtbl.mem found rel

(* The links a page is missing, given the URLs of its icon set. An authored link of a kind is kept and
   never doubled; an authored SVG icon gets the ICO beside it for browsers that do not take SVG.
   [svg] is a generated SVG icon (the identicon), linked only when the page has no icon. *)
let links ~has ~authored_svg ~ico ~svg ~apple ~manifest =
  (if has "icon" && not authored_svg then []
   else [ link [ ("rel", "icon"); ("href", ico); ("sizes", "32x32") ] ])
  @ (match svg with
    | Some s when not (has "icon") ->
        [ link [ ("rel", "icon"); ("href", s); ("type", "image/svg+xml") ] ]
    | _ -> [])
  @ (if has "apple-touch-icon" then []
     else [ link [ ("rel", "apple-touch-icon"); ("href", apple) ] ])
  @ if has "manifest" then [] else [ link [ ("rel", "manifest"); ("href", manifest) ] ]

(* The page's <title> text, for the manifest's name. *)
let title html =
  let rec go = function
    | [] -> None
    | H.Element { name = "title"; children; _ } :: _ ->
        Some
          (String.concat ""
             (List.filter_map (function H.Text t -> Some (Links.unescape t) | _ -> None) children))
    | H.Element { children; _ } :: rest -> (
        match go children with Some t -> Some t | None -> go rest)
    | _ :: rest -> go rest
  in
  go html

let%test "the identicon is stable per seed and differs between seeds" =
  identicon "https://a.example" = identicon "https://a.example"
  && identicon "https://a.example" <> identicon "https://b.example"

let%test "the manifest names its icons and marks the maskable one" =
  manifest ~name:"Tom & Co" ~icons:[ ("/a.png", 192, false); ("/m.png", 512, true) ]
  = {|{"name":"Tom & Co","icons":[{"src":"/a.png","sizes":"192x192","type":"image/png"},{"src":"/m.png","sizes":"512x512","type":"image/png","purpose":"maskable"}]}|}

let%test "authored links are kept and never doubled" =
  let html =
    [ link [ ("rel", "icon"); ("href", "a.png") ]; link [ ("rel", "manifest"); ("href", "m") ] ]
  in
  let l ~authored_svg =
    H.to_string
      (links ~has:(declared html) ~authored_svg ~ico:"/favicon.ico" ~svg:(Some "/i.svg")
         ~apple:"/a.png" ~manifest:"/m")
  in
  l ~authored_svg:false = "<link rel=\"apple-touch-icon\" href=\"/a.png\">"
  && l ~authored_svg:true
     = "<link rel=\"icon\" href=\"/favicon.ico\" sizes=\"32x32\"><link rel=\"apple-touch-icon\" \
        href=\"/a.png\">"
  && H.to_string
       (links
          ~has:(fun _ -> false)
          ~authored_svg:false ~ico:"/f.ico" ~svg:(Some "/i.svg") ~apple:"/a" ~manifest:"/m")
     = "<link rel=\"icon\" href=\"/f.ico\" sizes=\"32x32\"><link rel=\"icon\" href=\"/i.svg\" \
        type=\"image/svg+xml\"><link rel=\"apple-touch-icon\" href=\"/a\"><link rel=\"manifest\" \
        href=\"/m\">"

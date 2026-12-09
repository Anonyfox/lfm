(* Favicons from one source (6.2): the pure parts. Which files a source yields, the web manifest, the
   link tags a page gets, and the identicon used when no icon is given. *)
module H = Lfm_html.Html

(* The set one icon source yields. The apple-touch icon is opaque (iOS fills transparency with
   black); the maskable icon keeps its content inside the safe zone on an opaque square. *)
type size = Ico of int | Png of int | Apple of int | Maskable of int

(* What one icon source yields, one field per file: nothing is looked up by size. *)
type 'a set = { ico : 'a; apple : 'a; png192 : 'a; png512 : 'a; maskable : 'a }

let sizes =
  { ico = Ico 32; apple = Apple 180; png192 = Png 192; png512 = Png 512; maskable = Maskable 512 }

let map f s =
  {
    ico = f s.ico;
    apple = f s.apple;
    png192 = f s.png192;
    png512 = f s.png512;
    maskable = f s.maskable;
  }

let to_list s = [ s.ico; s.apple; s.png192; s.png512; s.maskable ]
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
(* How each icon is drawn: fitted into its square; the apple-touch icon opaque on white (iOS fills
   transparency with black), the maskable one padded to 70 % on white (its safe zone). *)
let out z path =
  let module I = Lfm_native.Image in
  let white = (255, 255, 255, 255) in
  match z with
  | Ico n -> I.out ~kind:I.Ico ~width:n ~height:n ~fit:(I.Pad 1.) path
  | Png n -> I.out ~kind:I.Png ~width:n ~height:n ~fit:(I.Pad 1.) path
  | Apple n -> I.out ~kind:I.Png ~width:n ~height:n ~fit:(I.Pad 1.) ~background:white path
  | Maskable n -> I.out ~kind:I.Png ~width:n ~height:n ~fit:(I.Pad 0.7) ~background:white path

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

let link attrs = H.element "link" attrs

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
      (links ~has:(Head.links html) ~authored_svg ~ico:"/favicon.ico" ~svg:(Some "/i.svg")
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

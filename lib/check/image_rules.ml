(* images.generated: an image says where it comes from (C2PA, the IPTC digital source type, a
   generator's signature), and a generated one may stand only where the concept plans one, never
   for what a buyer takes as real: a person, the product, a place. Its own metadata decides, so
   data-reason cannot excuse it. *)
open Lfm_base
module P = Lfm_native.Provenance
module K = Image_kind

let generated =
  Rule.define "images.generated"
    ~help:
      "Errors when an image's own metadata says it was generated (a C2PA manifest or the IPTC \
       digital source type naming trainedAlgorithmicMedia or compositeWithTrainedAlgorithmicMedia, \
       or a generator's signature: Stable Diffusion's parameters, a Software tag naming a \
       generator) and the page's concept.md plans no generated image, its Imagery row says photo, \
       or its alternative text or caption says it shows a person, the product or a place. Buyers \
       take such a picture as evidence. Photograph what must be real, or change the image's row to \
       generated with a job that only illustrates. data-reason cannot excuse it."
    "A generated image stands only where the concept plans one, never for a person, the product or \
     a place."

(* The row an image is: one whose Image cell names its file, or all of whose words name it. *)
let row_of ~lang rows image_words =
  let significant cell =
    List.filter
      (fun w -> String.length w >= 3 && not (Lfm_lang.Classes.mem_normal ~lang Function w))
      (Lfm_lang.Split.words (Lfm_lang.Split.normalise cell))
  in
  List.find_opt
    (fun (cell, _) ->
      match significant cell with
      | [] -> false
      | ws -> List.for_all (fun w -> List.mem w image_words) ws)
    rows

(* What a description says an image shows: [people], [product] and [places] of a language's pack
   (every pack's for a language without one), folded once, in that order. *)
let subjects = [ ("people", "a person"); ("product", "the product"); ("places", "a place") ]

let depicts =
  Lfm_lang.Once.table (fun key ->
      let lang = if key = "" then "und" else key in
      Some
        (Lfm_lang.Fold.patterns
           (List.map
              (fun (s, _) -> Lfm_lang.Pack.pattern s (Lfm_lang.Pack.entries ~lang s))
              subjects)))

(* The first subject a normalised description names, in that order, with its first word there, in
   the language the copy rules read the page in. *)
let depicted c text =
  let lang = Ctx.Fact.get c Copy_rules.language in
  let key = if Lfm_lang.Pack.known lang then Lang_tag.primary lang else "" in
  match Lfm_lang.Fold.scan (Option.get (depicts key)) [ text ] with
  | Ok found ->
      List.find_map
        (fun (k, (_, name)) ->
          match found.(k) with
          | Ok [| (s, e) :: _ |] -> Some (name, String.sub text s (e - s))
          | _ -> None)
        (List.mapi (fun k s -> (k, s)) subjects)
  | Error e ->
      Ctx.report c Base_rules.internal
        ("What image descriptions show could not be read: " ^ e)
        ~fix:"Report this to lfm with the page.";
      None

let check =
  Check.page "images.generated" ~media:Check.Both [ generated ] (fun c ->
      let page = Ctx.page c in
      let lang = Lfm_base.Lang_tag.primary (Copy_rules.page_language c) in
      let images, _ = Imagery.shown c in
      let offers =
        List.filter_map
          (fun (o : Page.offer) ->
            let n = String.trim o.name in
            if n = "" then None else Some (Lfm_lang.Split.normalise n))
          page.offers
      in
      List.iter
        (fun (im : Imagery.image) ->
          match Option.map (Ctx.made_at c) im.src with
          | Some (P.Generated what) ->
              (* An inlined image goes by its element: its data: URL names nothing. *)
              let name =
                match (im.src, im.el) with
                | Some s, _ when not (String.starts_with ~prefix:"data:" s) -> Text.quote s
                | _, Some el -> Dom.label (Ctx.dom c) el
                | _ -> "The share image"
              in
              let said = Imagery.described c im in
              let normal = Lfm_lang.Split.normalise said in
              let stands =
                match depicted c normal with
                | Some (subject, word) ->
                    Some
                      (Printf.sprintf "its description says it shows %s (%s)" subject
                         (Text.quote word))
                | None ->
                    List.find_map
                      (fun o ->
                        if o <> "" && Text.contains normal o then
                          Some
                            (Printf.sprintf "its description names the product (%s)" (Text.quote o))
                        else None)
                      offers
              in
              let why =
                match page.concept with
                | Some concept -> (
                    let planned = List.exists (fun (_, k) -> k = K.Generated) concept.images in
                    match row_of ~lang concept.images (Imagery.words c im) with
                    | Some (cell, K.Photo) ->
                        Some
                          (Printf.sprintf "concept.md plans it as a photo (Imagery row %s)"
                             (Text.quote cell))
                    | _ when stands <> None -> stands
                    | _ when not planned -> Some "concept.md plans no generated image"
                    | _ -> None)
                | None -> stands
              in
              Option.iter
                (fun why ->
                  Ctx.report c generated ?el:im.el
                    (Printf.sprintf "%s says it was generated (%s), but %s." name what why)
                    ~fix:
                      "Use a photograph where the image must be real: a person, the product, a \
                       place. A generated image may only illustrate, in a row of concept.md's \
                       Imagery table whose Kind is generated.")
                why
          | _ -> ())
        images)

let checks = [ check ]

(* ── Tests ── *)

let%fixture run ?concept ?(offers = []) ?(lang = "en")
    ?(made = P.Generated "C2PA manifest: trainedAlgorithmicMedia") body =
  let p =
    Probe.page ~url:"https://x.dev/p/"
      (Printf.sprintf "<!doctype html><html lang=\"%s\"><body>%s</body></html>" lang body)
  in
  let made u = if Text.contains u "/p/" then made else P.Unknown in
  let concept =
    Option.map
      (fun images ->
        {
          Page.colors = [];
          families = [];
          imagery = List.length images;
          images;
          use = [];
          avoid = [];
          spine = [];
        })
      concept
  in
  Engine.run (Engine.plan checks) { p with made; concept; offers }
  |> List.map (fun (d : Diagnostic.t) -> d.message)

let%fixture img ?(alt = "") src =
  Printf.sprintf {|<img src="%s" alt="%s" width="8" height="6">|} src alt

let%test "a generated image where the concept plans none, or plans its row as a photo" =
  (match run ~concept:[ ("fridge rota", K.Photo) ] (img "rota.jpg") with
    | [ m ] ->
        Text.contains m "concept.md plans no generated image" && Text.contains m "C2PA manifest"
    | _ -> false)
  &&
  match
    run ~concept:[ ("fridge rota", K.Photo); ("night sky", K.Generated) ] (img "fridge-rota.jpg")
  with
  | [ m ] -> Text.contains m "plans it as a photo (Imagery row \"fridge rota\")"
  | _ -> false

let%test
    "a generated image standing in for a person, the product or a place, with or without a concept"
    =
  (match run (img ~alt:"Our founder at the bench" "a.jpg") with
    | [ m ] -> Text.contains m "shows a person (\"founder\")"
    | _ -> false)
  && (match
        run ~lang:"de"
          ~concept:[ ("night sky", K.Generated) ]
          (Printf.sprintf "<figure>%s<figcaption>Unsere Bäckerei</figcaption></figure>"
             (img "sky.jpg"))
      with
    | [ m ] -> Text.contains m "shows a place (\"bäckerei\")"
    | _ -> false)
  &&
  match
    run
      ~offers:[ { Page.key = "kit"; sku = "k"; name = "Rota Kit"; checkout = None; price = None } ]
      (img ~alt:"The rota kit on a fridge door" "b.jpg")
  with
  | [ m ] -> Text.contains m "names the product (\"rota kit\")"
  | _ -> false

let%test
    "quiet: a generated image in its generated row, a photo, an image that says nothing, and \
     data-reason does not excuse" =
  run ~concept:[ ("night sky", K.Generated) ] (img ~alt:"Stars over a dark field" "night-sky.jpg")
  = []
  && run ~made:P.Photo (img ~alt:"Our founder" "a.jpg") = []
  && run ~made:P.Unknown ~concept:[] (img ~alt:"Our founder" "a.jpg") = []
  && run (img ~alt:"Stars over a dark field" "a.jpg") = []
  && List.length
       (run
          (Printf.sprintf "<div data-reason=\"V001: the buyers asked\">%s</div>"
             (img ~alt:"Our team" "a.jpg")))
     = 1

let%fixture shows ?lang alt =
  match run ?lang (img ~alt "a.jpg") with
  | [ m ] -> (
      match Text.find m "it shows " with
      | Some i -> Some (String.sub m (i + 9) (String.length m - i - 10))
      | None -> None)
  | _ -> None

let%test
    "the page language's pack says what a description shows; a word ordinary in another language \
     is none" =
  shows "Nurse checking the rota at 4am" = Some "a person (\"nurse\")"
  && shows ~lang:"de" "Die Gründerin in ihrer Werkstatt" = Some "a person (\"gründerin\")"
  && shows ~lang:"fr" "Notre boulangerie, rue Oberkampf" = Some "a place (\"boulangerie\")"
  && shows ~lang:"es" "El producto en la mesa" = Some "the product (\"producto\")"
  && shows ~lang:"pl" "Para na spacerze" = Some "a person (\"para\")"
  && shows ~lang:"de" "Ein Kind malt" = Some "a person (\"kind\")"
  && shows "Abstract shapes in amber light" = None
  && shows ~lang:"es" "Una vista para todos" = None
  && shows "Via the kind of night" = None
  && shows ~lang:"" "Una via di Roma" = Some "a place (\"via\")"

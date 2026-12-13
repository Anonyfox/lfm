open Lfm_base
module C = Lfm_concept.Concept

type t = {
  title : string;
  description : string;
  back_cover : string;
  tags : string list;
  price : (int * string) option;
  ai_used : bool;
  ai_text : string;
  ai_images : string;
  ai_tools : string;
  ai_disclosure : string;
}

let file = "listing.md"

(* A product in several languages lists once per language: listing.md in the product's own
   language, listing.<lang>.md for each other, by the language's first subtag. *)
let primary lang =
  String.lowercase_ascii
    (match String.index_opt lang '-' with Some i -> String.sub lang 0 i | None -> lang)

let file_for ~default lang =
  if primary lang = primary default then file else "listing." ^ primary lang ^ ".md"

let language_of name =
  match String.split_on_char '.' name with
  | [ "listing"; l; "md" ] when l <> "" && String.for_all (fun c -> c >= 'a' && c <= 'z') l ->
      Some l
  | _ -> None

let specs =
  List.map
    (fun name -> { C.name; optional = name = "Back cover" })
    [ "Title"; "Description"; "Back cover"; "Tags"; "Price"; "AI" ]

let max_title = 140
let min_description = 200
let max_back_cover = 1200
let max_tags = 13
let max_tag = 20

(* A web address or email in shop copy. *)
let link text =
  let lower = String.lowercase_ascii text in
  let words = Text.words lower in
  List.find_opt
    (fun w ->
      String.starts_with ~prefix:"http://" w
      || String.starts_with ~prefix:"https://" w
      || String.starts_with ~prefix:"www." w
      || String.contains w '@'
         && String.contains
              (String.sub w (String.index w '@') (String.length w - String.index w '@'))
              '.')
    words

(* Etsy asks AI use stated in the description: lfm writes the one line, in the listing's language,
   so no agent's apology or tool list reaches a buyer. Every other shop asks in its own form. *)
let disclosure lang =
  match primary lang with
  | "de" -> "Mit KI-Werkzeugen erstellt."
  | "fr" -> "Réalisé avec des outils d'IA."
  | "es" -> "Hecho con herramientas de IA."
  | "it" -> "Realizzato con strumenti di IA."
  | "nl" -> "Gemaakt met AI-tools."
  | "pt" -> "Feito com ferramentas de IA."
  | "pl" -> "Wykonano przy użyciu narzędzi AI."
  | _ -> "Made with AI tools."

(* What a buyer reads in a listing, with its AI section blanked line for line: that section exists
   to declare the use, for the shops' own questions. *)
let buyer_text text =
  let inside = ref false in
  String.split_on_char '\n' text
  |> List.map (fun l ->
      let low = String.lowercase_ascii (String.trim l) in
      if String.starts_with ~prefix:"## " low then inside := low = "## ai";
      if !inside then "" else l)
  |> String.concat "\n"

let leaks ?(lang = "en") ?(about_ai = false) ?(fiction = false) ~file:path text =
  Lfm_lang.Leak.scan ~lang ~fiction ~ai:about_ai ~hedges:true (buyer_text text)
  |> List.filteri (fun i _ -> i < 3)
  |> List.map (fun (h : Lfm_lang.Leak.hit) ->
      Rule.at Deliver_rules.meta path ~line:h.line
        (Printf.sprintf "The listing %s: %s" (Lfm_lang.Leak.message h.kind) (Text.quote h.sentence))
        ~fix:
          (match h.kind with
          | Ai | Made ->
              "Delete it. AI use goes in the AI section as Text, Images and Tools; lfm writes the \
               one line Etsy asks for and every other shop asks in its own form."
          | Hedge | Invented -> "Delete it and say what the product does."
          | Draft -> "Delete it: it was left from writing the listing."))

let check ?lang ?copy ?(ai_art = false) ?about_ai ?fiction ~file:path ~offer text =
  let found = ref [] in
  let add line message hint =
    found := Rule.at Deliver_rules.listing path ~line message ~fix:hint :: !found
  in
  let doc, problems, last =
    C.parse_format ~heading:"# Listing: " ~what:"<product name>" ~specs ~file:path text
  in
  List.iter (fun (p : Lfm_research.Md.problem) -> add p.line p.message p.hint) problems;
  List.iter
    (fun (s : C.spec) ->
      if (not s.optional) && C.find doc s.name = None then
        add last ("Missing section " ^ s.name ^ ".") "Write every section; shops ask for each.")
    specs;
  let first (s : C.section) =
    match s.lines with
    | l :: _ -> String.trim (Option.value ~default:l.text (Text.drop_prefix ~prefix:"- " l.text))
    | [] -> ""
  in
  let title =
    match C.find doc "Title" with
    | None -> ""
    | Some s ->
        let t = first s in
        let n = Utf8.length t in
        if n = 0 then
          add s.line "Title is empty."
            "Write the shop title: what it is, for whom, the sizes; the words buyers search first."
        else if n > max_title then
          add s.line
            (Printf.sprintf "Title has %d characters; Etsy takes %d." n max_title)
            "Cut it to the product, the buyer and the formats.";
        t
  in
  let description =
    match C.find doc "Description" with
    | None -> ""
    | Some s ->
        let d = C.text s in
        let n = Utf8.length d in
        if n < min_description then
          add s.line
            (Printf.sprintf "Description has %d characters; shops want at least %d." n
               min_description)
            "Say what is included, the sizes, how it works, what buyers need, and that nothing is \
             shipped.";
        (match link d with
        | Some w ->
            add s.line
              (Printf.sprintf
                 "Description contains %s; shops refuse links and contact details there."
                 (Text.quote w))
              "Remove it; Etsy also forbids sending buyers off Etsy."
        | None -> ());
        d
  in
  let back_cover =
    match C.find doc "Back cover" with
    | None -> ""
    | Some s ->
        let d = C.text s in
        let n = Utf8.length d in
        if n = 0 || n > max_back_cover then
          add s.line
            (Printf.sprintf "Back cover has %d characters; write 1 to %d." n max_back_cover)
            "A few short paragraphs fit the paperback's back beside the barcode.";
        d
  in
  let tags =
    match C.find doc "Tags" with
    | None -> []
    | Some s ->
        let tags = List.map (fun (l : C.line) -> (l.n, String.trim l.text)) (C.items s) in
        List.iter
          (fun (n, t) ->
            let k = Utf8.length t in
            if k > max_tag then
              add n
                (Printf.sprintf "Tag %s has %d characters; Etsy takes %d." (Text.quote t) k max_tag)
                "Shorten it to the phrase buyers type.")
          tags;
        if List.length tags > max_tags then
          add s.line
            (Printf.sprintf "%d tags; Etsy takes %d." (List.length tags) max_tags)
            "Keep the phrases buyers search most.";
        List.map snd tags
  in
  let price =
    match C.find doc "Price" with
    | None -> None
    | Some s -> (
        let raw = first s in
        let parsed =
          match String.split_on_char ' ' raw |> List.filter (( <> ) "") with
          | [ amount; currency ] -> (
              match Money.scale currency with
              | Some sc ->
                  Option.map
                    (fun m -> (m, String.uppercase_ascii currency))
                    (Money.minor_of_written amount sc)
              | None -> None)
          | _ -> None
        in
        match (parsed, offer) with
        | None, _ ->
            add s.line
              (Printf.sprintf "%s is not a price." (Text.quote raw))
              "Write it as 12.00 EUR.";
            None
        | Some (m, c), Some (om, oc) when String.uppercase_ascii oc = c && om <> m ->
            add s.line
              (Printf.sprintf "The shop price %s differs from the page's offer %s."
                 (Money.show m c (Money.scale c))
                 (Money.show om oc (Money.scale oc)))
              "Sell at one price everywhere: buyers compare, and in Germany it is the law for many \
               products.";
            Some (m, c)
        | Some p, _ -> Some p)
  in
  let ai_used, ai_text, ai_images, ai_tools, ai_disclosure =
    match C.find doc "AI" with
    | None -> (false, "", "", "", "")
    | Some s ->
        (* "Text: none", as a list item or a plain line. *)
        let field k =
          List.find_map
            (fun (l : C.line) ->
              let t = String.trim l.text in
              let t = Option.value ~default:t (Text.drop_prefix ~prefix:"- " t) in
              Option.map String.trim (Text.drop_prefix ~prefix:(k ^ ":") t))
            s.lines
          |> Option.value ~default:""
        in
        let text = field "Text" and images = field "Images" in
        let level v = List.mem v [ "none"; "assisted"; "generated" ] in
        if not (level text && level images) then
          add s.line "Text and Images must each be none, assisted or generated."
            "Declare AI use honestly: Etsy asks, and some shops refuse generated work.";
        if ai_art && images = "none" then
          add s.line
            "The pictures are drawn or generated with AI, and the listing says Images: none."
            "Declare them: Images: generated (or assisted, when a person reworked them), with the \
             tools.";
        let used = (text <> "none" && text <> "") || (images <> "none" && images <> "") in
        let tools = field "Tools" in
        if used && tools = "" then
          add s.line "AI use is declared without Tools." "Name the tools, as the shops ask.";
        if field "Statement" <> "" then
          add s.line "The AI section has a Statement; lfm writes Etsy's line itself."
            "Delete the Statement line.";
        ( used,
          text,
          images,
          tools,
          if used then disclosure (Option.value ~default:"en" lang) else "" )
  in
  (* The copy rules on the title and the description, as on the page: buyers read both, and a
     marketplace text is where generated copy is likeliest. *)
  let prose =
    let block (l : C.line) =
      let t = String.trim (Option.value ~default:l.text (Text.drop_prefix ~prefix:"- " l.text)) in
      if t = "" then None else Some (t, Diagnostic.file ~line:l.n path)
    in
    List.concat_map
      (fun name ->
        match C.find doc name with Some s -> List.filter_map block s.lines | None -> [])
      [ "Title"; "Description"; "Back cover" ]
  in
  let copied = Lfm_check.Text_check.check_blocks ?lang ?copy prose in
  ( {
      title;
      description;
      back_cover;
      tags;
      price;
      ai_used;
      ai_text;
      ai_images;
      ai_tools;
      ai_disclosure;
    },
    (* A product whose title names AI is about AI: it may say so, never how it was made. *)
    let about_ai =
      match about_ai with
      | Some a -> a
      | None -> Lfm_lang.Leak.names_ai ~lang:(Option.value ~default:"en" lang) title
    in
    List.rev !found @ leaks ?lang ~about_ai ?fiction ~file:path text @ copied )

let plain md =
  String.split_on_char '\n' md
  |> List.map (fun line ->
      let line =
        List.fold_left
          (fun l m -> Text.replace_all l ~sub:m ~by:"")
          line [ "**"; "__"; "### "; "## " ]
      in
      let t = String.trim line in
      if String.starts_with ~prefix:"- " t || String.starts_with ~prefix:"* " t then
        "• " ^ String.sub t 2 (String.length t - 2)
      else line)
  |> String.concat "\n" |> String.trim

let%fixture good () =
  String.concat "\n"
    [
      "# Listing: Kitchen Binder";
      "## Title";
      "Kitchen Binder: printable HACCP lists for cafés, A4 and Letter";
      "## Description";
      String.make 210 'x';
      "## Tags";
      "- haccp binder";
      "- food safety";
      "## Price";
      "29.00 EUR";
      "## AI";
      "- Text: assisted";
      "- Images: none";
      "- Tools: Claude";
    ]

let%test "a listing that fits every shop has no findings, and its fields are read" =
  let l, found = check ~file:"listing.md" ~offer:(Some (2900, "EUR")) (good ()) in
  found = []
  && l.tags = [ "haccp binder"; "food safety" ]
  && l.price = Some (2900, "EUR")
  && l.ai_used

let%test "what shops refuse is found at its line" =
  let bad =
    Text.replace_all (good ()) ~sub:"29.00 EUR" ~by:"25.00 EUR"
    |> Text.replace_all ~sub:"- food safety" ~by:"- a tag far longer than twenty characters"
    |> Text.replace_all ~sub:(String.make 210 'x') ~by:"Mail me at me@example.com"
  in
  let _, found = check ~file:"listing.md" ~offer:(Some (2900, "EUR")) bad in
  List.map (fun (d : Diagnostic.t) -> d.message) found
  = [
      "Description has 25 characters; shops want at least 200.";
      "Description contains \"me@example.com\"; shops refuse links and contact details there.";
      "Tag \"a tag far longer than twenty characters\" has 39 characters; Etsy takes 20.";
      "The shop price 25.00 EUR differs from the page's offer 29.00 EUR.";
    ]

let%test "the AI fields may be plain lines too" =
  let _, found =
    check ~file:"listing.md" ~offer:None
      (Text.replace_all (good ()) ~sub:"- Text: assisted\n- Images: none"
         ~by:"Text: assisted\nImages: none")
  in
  found = []

let%test "Markdown becomes the plain text Etsy shows" =
  plain "## What you get\n- **72** pages\n- A4 and Letter"
  = "What you get\n• 72 pages\n• A4 and Letter"

let%test "the title and description get the page's copy rules, at their lines in listing.md" =
  let sloppy =
    Text.replace_all (good ()) ~sub:(String.make 210 'x')
      ~by:
        ("Unlock your full potential with this binder. " ^ String.make 170 'y'
       ^ "\n\nLorem ipsum dolor sit amet.")
  in
  let _, found = check ~lang:"en" ~file:"listing.md" ~offer:(Some (2900, "EUR")) sloppy in
  let at rule =
    List.filter_map
      (fun (d : Diagnostic.t) ->
        match d.location with
        | Some { at = Some p; _ } when Rule_id.to_string d.rule = rule -> Some p.line
        | _ -> None)
      found
  in
  at "copy.tells" = [ 5 ] && at "copy.placeholder" = [ 7 ]

let%test "pictures drawn or generated with AI are declared: Images is not none" =
  let says (_, found) =
    List.exists (fun (d : Diagnostic.t) -> Text.contains d.message "Images: none") found
  in
  says (check ~ai_art:true ~file:"listing.md" ~offer:(Some (2900, "EUR")) (good ()))
  && not (says (check ~file:"listing.md" ~offer:(Some (2900, "EUR")) (good ())))

let%test "Back cover is optional, keeps its paragraphs and is capped" =
  let with_back b =
    check ~file:"listing.md" ~offer:None
      (Text.replace_all (good ()) ~sub:"## Tags" ~by:("## Back cover\n" ^ b ^ "\n## Tags"))
  in
  let l, found = with_back "One.\n\nTwo." in
  let _, long = with_back (String.make 1300 'x') in
  found = [] && l.back_cover = "One.\n\nTwo." && List.length long = 1

let%prop
    "never raises on listing-like input; findings sit at lines, prices and tags are what shops \
     take [budget 500ms: 200 generated listings, the copy rules on each]" =
  let lines = Array.of_list (String.split_on_char '\n' (good ())) in
  let pieces =
    [
      "## Back cover";
      "## Price";
      "## Tags";
      "-1.00 EUR";
      "12,5 EUR";
      "99999999999999999999.99 USD";
      "12.00";
      "- Text: generated";
      "- Text: maybe";
      "- " ^ String.make 30 't';
      "[link](https://example.org)";
      "Mail me at a@b.c";
      "**";
      "";
    ]
  in
  let gen =
    QCheck2.Gen.(
      map (String.concat "\n")
        (list_size (int_range 0 30)
           (oneof
              [
                map (fun i -> lines.(i)) (int_bound (Array.length lines - 1));
                oneof_list pieces;
                string_small;
              ])))
  in
  Fennec_hunt_prop.forall ~count:200 gen (fun text ->
      let n = List.length (String.split_on_char '\n' text) in
      let l, found = check ~file:"listing.md" ~offer:None text in
      ignore (plain l.description);
      List.for_all
        (fun (d : Diagnostic.t) ->
          match d.location with
          | Some { at = Some p; _ } -> p.line >= 1 && p.line <= n + 1
          | _ -> true)
        found
      && (match l.price with Some (minor, _) -> minor >= 0 | None -> true)
      && List.for_all (fun t -> String.trim t = t) l.tags)

let%test "a listing per language: listing.md in the product's own, listing.<lang>.md for others" =
  file_for ~default:"en" "en-US" = "listing.md"
  && file_for ~default:"en" "de" = "listing.de.md"
  && file_for ~default:"de-AT" "de" = "listing.md"
  && language_of "listing.de.md" = Some "de"
  && language_of "listing.md" = None
  && language_of "listing-de.md" = None

let%test "the listing a buyer reads names no AI and hedges nothing; the AI section may" =
  let leaked =
    Text.replace_all (good ()) ~sub:(String.make 210 'x')
      ~by:(String.make 200 'x' ^ " I used ChatGPT to write this. Not legal advice.")
  in
  let ids (_, found) =
    List.filter_map
      (fun (d : Diagnostic.t) ->
        if Rule_id.to_string d.rule = "deliver.meta" then Some d.message else None)
      found
  in
  List.length (ids (check ~file:"listing.md" ~offer:None leaked)) = 2
  && ids (check ~file:"listing.md" ~offer:None (good ())) = []
  && ids
       (check ~about_ai:true ~file:"listing.md" ~offer:None
          (Text.replace_all (good ()) ~sub:(String.make 210 'x')
             ~by:(String.make 200 'x' ^ " A course on prompting AI tools.")))
     = []

let%test "lfm writes Etsy's AI line in the listing's language; a Statement is refused" =
  let l, _ = check ~lang:"de" ~file:"listing.md" ~offer:None (good ()) in
  let _, found =
    check ~file:"listing.md" ~offer:None (good () ^ "\n- Statement: I used AI, sorry.")
  in
  l.ai_disclosure = "Mit KI-Werkzeugen erstellt."
  && List.exists (fun (d : Diagnostic.t) -> Text.contains d.message "Statement") found

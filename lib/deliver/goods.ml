open Lfm_base

type file = { name : string; bytes : string; label : string; note : string }
type cover = { image : string; ratio : float }

type t = {
  name : string;
  version : string;
  byline : string;
  about : string list;
  summary : string;
  thanks : string;
  links : Download.link list;
  files : file list;
  served : (string * string) list;
  facts : string list;
  cover : unit -> cover option;
  images : Painted.image list;
  schema : string;
  meta : (string * string) list;
  parts : (string * t) list;
  prose : Prose.t list;
}

let v ?(version = "") ?(byline = "") ?(about = []) ?(summary = "") ?(thanks = "") ?(links = [])
    ?(served = []) ?(facts = []) ?(cover = fun () -> None) ?(images = []) ?(schema = "CreativeWork")
    ?(meta = []) ?(parts = []) ?(prose = []) ~name files =
  {
    name;
    version;
    byline;
    about;
    summary;
    thanks;
    links;
    files;
    served;
    facts;
    cover;
    images;
    schema;
    meta;
    parts;
    prose;
  }

let lead ?(lang = "en") ~max text =
  let text = String.trim text in
  if String.length text <= max then text
  else
    let fits, _ =
      List.fold_left
        (fun (acc, n) s ->
          let n = n + String.length s + 1 in
          if acc = [] || n <= max + 1 then (s :: acc, n) else (acc, max_int / 2))
        ([], 0)
        (List.map String.trim (Lfm_lang.Split.sentence_texts ~lang text))
    in
    let joined = String.concat " " (List.rev fits) in
    if String.length joined <= max then joined
    else
      (* One sentence longer than [max]: cut at the last space before it. *)
      let cut = match String.rindex_from_opt joined max ' ' with Some i -> i | None -> max in
      String.sub joined 0 cut ^ "\xe2\x80\xa6"

let first_page pdf =
  let key =
    Painted.key [ "first page as a cover"; Digest.string pdf; Lfm_native.Image.encoder () ]
  in
  let ratio = ref None in
  let paint () =
    match Lfm_native.Print.pages ~scale:2. ~format:`Jpeg pdf with
    | Ok ((p : Lfm_native.Print.page) :: _, _) ->
        ratio := Some (float_of_int p.width /. float_of_int p.height);
        Ok p.image
    | Ok ([], _) -> Error "no page"
    | Error e -> Error e
  in
  match Painted.cached key paint with
  | Error _ -> None
  | Ok image -> (
      match !ratio with
      | Some ratio -> Some { image; ratio }
      | None -> (
          (* Kept from before: its size is in the JPEG's header. *)
          match Lfm_native.Image.probe [ ((), image) ] with
          | Ok [ ((), Ok i) ] when i.height > 0 ->
              Some { image; ratio = float_of_int i.width /. float_of_int i.height }
          | _ -> None))

let subtitle ~lang (g : t) =
  let w = Words.for_lang lang in
  String.concat " \xc2\xb7 "
    (List.filter (( <> ) "")
       [ g.byline; (if g.version = "" then "" else w.version ^ " " ^ g.version) ])

let section ?(heading = "") (g : t) =
  {
    Download.heading;
    links = g.links;
    files =
      List.map
        (fun (f : file) ->
          { Download.name = f.name; label = f.label; note = f.note; size = String.length f.bytes })
        g.files;
  }

let sections (g : t) =
  if g.parts = [] then [ section g ] else List.map (fun (heading, p) -> section ~heading p) g.parts

let rec all_files (g : t) = g.files @ List.concat_map (fun (_, p) -> all_files p) g.parts
let rec all_served (g : t) = g.served @ List.concat_map (fun (_, p) -> all_served p) g.parts

let files_at path (g : t) =
  List.map (fun (f : file) -> (path ^ "/" ^ f.name, f.bytes)) (all_files g)
  @ List.map (fun (n, b) -> (path ^ "/" ^ n, b)) (all_served g)

let sold ~lang ~path (g : t) =
  let w = Words.for_lang lang in
  let page =
    Download.html
      {
        lang;
        heading = Words.fill w.heading g.name;
        title = g.name;
        subtitle = subtitle ~lang g;
        about = g.about;
        thanks = (if g.thanks = "" then w.thanks else g.thanks);
        sections = sections g;
        keep = w.keep;
        public = None;
      }
  in
  (path ^ "/index.html", page) :: files_at path g

type back = { label : string; href : string }

let mime name =
  match String.lowercase_ascii (Filename.extension name) with
  | ".pdf" -> "application/pdf"
  | ".epub" -> "application/epub+zip"
  | ".zip" -> "application/zip"
  | ".docx" -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
  | ".pptx" -> "application/vnd.openxmlformats-officedocument.presentationml.presentation"
  | ".xlsx" -> "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
  | ".html" -> "text/html"
  | ".bib" -> "application/x-bibtex"
  | _ -> "application/octet-stream"

let free ~lang ~path ~url ~back (g : t) =
  let w = Words.for_lang lang in
  let address name =
    match url with Some u -> u ^ Href.percent_encode_segment name | None -> name
  in
  let ours v =
    List.exists (fun (f : file) -> f.name = v) (all_files g) || List.mem_assoc v (all_served g)
  in
  let s k v = if v = "" then [] else [ (k, `String v) ] in
  let json_ld : Json.t =
    `Assoc
      ([ ("@context", `String "https://schema.org"); ("@type", `String g.schema) ]
      @ s "name" g.name @ s "description" g.summary
      @ (match url with Some u -> [ ("url", `String u) ] | None -> [])
      @ s "inLanguage" lang @ s "version" g.version
      @ (if g.byline = "" then [] else [ ("author", `Assoc [ ("name", `String g.byline) ]) ])
      @ [ ("isAccessibleForFree", `Bool true) ]
      @
      match all_files g with
      | [] -> []
      | fs ->
          [
            ( "encoding",
              `List
                (List.map
                   (fun (f : file) ->
                     `Assoc
                       [
                         ("@type", `String "MediaObject");
                         ("name", `String f.name);
                         ("contentUrl", `String (address f.name));
                         ("encodingFormat", `String (mime f.name));
                         ("contentSize", `String (Download.size (String.length f.bytes)));
                       ])
                   fs) );
          ])
  in
  let page =
    Download.nodes
      {
        lang;
        heading = g.name;
        title = g.name;
        subtitle = subtitle ~lang g;
        about = (if g.about = [] && g.summary <> "" then [ g.summary ] else g.about);
        thanks = "";
        sections = sections g;
        keep = "";
        public =
          Some
            {
              canonical = url;
              description = g.summary;
              json_ld;
              meta = List.map (fun (k, v) -> (k, if ours v then address v else v)) g.meta;
              back =
                Option.map
                  (fun (b : back) ->
                    ( (if g.byline = "" then b.label else Words.fill w.more g.byline ^ ": " ^ b.label),
                      b.href ))
                  back;
            };
      }
  in
  ((path ^ "/index.html", Html.to_string page) :: files_at path g, page)

(* ── Tests ── *)

let%test "a lead is whole sentences within the limit, or the first cut at a word" =
  lead ~max:40 "One short line. Then a second one that runs long." = "One short line."
  && lead ~max:100 "Fits." = "Fits."
  && lead ~max:12 "A very long first sentence." = "A very long\xe2\x80\xa6"

let%fixture goods () =
  v ~name:"The Four-Day Week" ~version:"1.0" ~byline:"Riverside Lab"
    ~summary:"What the national pilots measured." ~schema:"ScholarlyArticle"
    ~meta:[ ("citation_title", "The Four-Day Week"); ("citation_pdf_url", "four-day week.pdf") ]
    [ { name = "four-day week.pdf"; bytes = "%PDF"; label = "PDF"; note = "Print or read." } ]

let%test "a sold product's page is unlisted, thanks the buyer and serves its files beside it" =
  match sold ~lang:"en" ~path:"q7m2xk9vbp4tw8rn" (goods ()) with
  | [ ("q7m2xk9vbp4tw8rn/index.html", page); ("q7m2xk9vbp4tw8rn/four-day week.pdf", "%PDF") ] ->
      String.starts_with ~prefix:"<!doctype html>" page
      && List.for_all (Text.contains page)
           [
             {|<meta name="robots" content="noindex, nofollow">|};
             "Download: The Four-Day Week";
             "Thank you for your order";
             "Riverside Lab \xc2\xb7 Version 1.0";
           ]
  | _ -> false

let%test
    "a freebie's page is public: canonical, described, its JSON-LD and meta, and a link back to \
     the page that sells" =
  match
    free ~lang:"en" ~path:"four-day-week-paper" ~url:(Some "https://x.dev/four-day-week-paper/")
      ~back:(Some { label = "The full report"; href = "/" })
      (goods ())
  with
  | (_, page) :: _, _ ->
      (not (Text.contains page "noindex"))
      && (not (Text.contains page "Thank you"))
      && List.for_all (Text.contains page)
           [
             {|<link rel="canonical" href="https://x.dev/four-day-week-paper/">|};
             {|<meta name="description" content="What the national pilots measured.">|};
             {|"@type":"ScholarlyArticle"|};
             {|"contentUrl":"https://x.dev/four-day-week-paper/four-day%20week.pdf"|};
             {|"isAccessibleForFree":true|};
             {|<meta name="citation_title" content="The Four-Day Week">|};
             {|<meta name="citation_pdf_url" content="https://x.dev/four-day-week-paper/four-day%20week.pdf">|};
             {|<a href="/">More from Riverside Lab: The full report</a>|};
           ]
  | [], _ -> false

let%test "a bundle's download names each unit above its files" =
  let page =
    Download.html
      {
        lang = "en";
        heading = "Download: Kit";
        title = "Kit";
        subtitle = "";
        about = [];
        thanks = "";
        sections = sections (v ~name:"Kit" ~parts:[ ("Deck", goods ()); ("Paper", goods ()) ] []);
        keep = "";
        public = None;
      }
  in
  match (Text.find page "<h2>Deck</h2>", Text.find page "<h2>Paper</h2>") with
  | Some a, Some b -> a < b
  | _ -> false

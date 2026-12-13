type file = { name : string; label : string; note : string; size : int }
type link = { label : string; url : string; note : string }
type section = { heading : string; links : link list; files : file list }

type public = {
  canonical : string option;
  description : string;
  json_ld : Lfm_base.Json.t;
  meta : (string * string) list;
  back : (string * string) option;
}

type t = {
  lang : string;
  heading : string;
  title : string;
  subtitle : string;
  about : string list;
  thanks : string;
  sections : section list;
  keep : string;
  public : public option;
}

let size n =
  if n < 1000 * 1000 then Printf.sprintf "%d KB" (max 1 ((n + 500) / 1000))
  else Printf.sprintf "%.1f MB" (float_of_int n /. 1e6)

let css =
  {|body{margin:0;font:17px/1.55 system-ui,sans-serif;color:#1a1a1a;background:#fafaf8}
main{max-width:34rem;margin:0 auto;padding:3rem 1.25rem}
h1{font-size:1.7rem;line-height:1.2;margin:0 0 .3rem}
h2{font-size:1.2rem;margin:2rem 0 .8rem}
.sub{margin:0 0 2rem;color:#4a4a4a}
ul{list-style:none;padding:0;margin:0 0 2rem}
li{margin:0 0 1rem}
a.file{display:inline-block;padding:.7rem 1rem;color:#fff;background:#222;text-decoration:none;font-weight:600}
a.file:focus-visible,a.link:focus-visible{outline:3px solid #1a1a1a;outline-offset:2px}
a.link{display:inline-block;padding:.8rem 1.1rem;color:#fff;background:#1d6b3a;text-decoration:none;font-weight:700}
.note{display:block;margin-top:.3rem;font-size:.9rem;color:#4a4a4a}
.back a{color:#1a1a1a;font-weight:600}|}

let nodes d =
  let a k v = (k, Some (Html.escape_text v)) in
  let el = Html.el and txt = Html.escaped in
  let meta k v = el ~attrs:[ a "name" k; a "content" v ] "meta" [] in
  let prop k v = el ~attrs:[ a "property" k; a "content" v ] "meta" [] in
  let head =
    match d.public with
    | None -> [ meta "robots" "noindex, nofollow"; meta "referrer" "no-referrer" ]
    | Some p ->
        (if p.description = "" then [] else [ meta "description" p.description ])
        @ (match p.canonical with
          | Some u -> [ el ~attrs:[ a "rel" "canonical"; a "href" u ] "link" []; prop "og:url" u ]
          | None -> [])
        @ [ prop "og:type" "website"; prop "og:title" d.title ]
        @ (if p.description = "" then [] else [ prop "og:description" p.description ])
        @ List.map (fun (k, v) -> meta k v) p.meta
        @ [
            el
              ~attrs:[ a "type" "application/ld+json" ]
              "script"
              [
                Html.raw
                  (Lfm_base.Text.replace_all ~sub:"</" ~by:"<\\/"
                     (Lfm_base.Json.to_string p.json_ld));
              ];
          ]
  in
  let section (s : section) =
    (if s.heading = "" then [] else [ el "h2" [ txt s.heading ] ])
    @ (if s.links = [] then []
       else
         [
           el "ul"
             (List.map
                (fun (l : link) ->
                  el "li"
                    [
                      el ~attrs:[ a "class" "link"; a "href" l.url ] "a" [ txt l.label ];
                      el ~attrs:[ a "class" "note" ] "span" [ txt l.note ];
                    ])
                s.links);
         ])
    @
    if s.files = [] then []
    else
      [
        el "ul"
          (List.map
             (fun (f : file) ->
               el "li"
                 [
                   el
                     ~attrs:[ a "class" "file"; a "href" f.name; ("download", None) ]
                     "a"
                     [ txt (Printf.sprintf "%s (%s)" f.label (size f.size)) ];
                   el ~attrs:[ a "class" "note" ] "span" [ txt f.note ];
                 ])
             s.files);
      ]
  in
  [
    Html.doctype "doctype html";
    el
      ~attrs:[ a "lang" d.lang ]
      "html"
      [
        el "head"
          ([
             el ~attrs:[ a "charset" "utf-8" ] "meta" [];
             el
               ~attrs:[ a "name" "viewport"; a "content" "width=device-width, initial-scale=1" ]
               "meta" [];
           ]
          @ head
          @ [ el "title" [ txt d.heading ]; el "style" [ Html.raw css ] ]);
        el "body"
          [
            el "main"
              ([ el "h1" [ txt d.title ] ]
              @ (if d.subtitle = "" then []
                 else [ el ~attrs:[ a "class" "sub" ] "p" [ txt d.subtitle ] ])
              @ List.map (fun p -> el ~attrs:[ a "class" "about" ] "p" [ txt p ]) d.about
              @ (if d.thanks = "" then [] else [ el "p" [ txt d.thanks ] ])
              @ List.concat_map section d.sections
              @ (if d.keep = "" then [] else [ el "p" [ txt d.keep ] ])
              @
              match d.public with
              | Some { back = Some (label, href); _ } ->
                  [
                    el
                      ~attrs:[ a "class" "back" ]
                      "p"
                      [ el ~attrs:[ a "href" href ] "a" [ txt label ] ];
                  ]
              | _ -> []);
          ];
      ];
  ]

let html d = Html.to_string (nodes d)

let%test
    "the download page lists each file with its size, stays out of search and sends no referrer" =
  let page =
    html
      {
        lang = "de";
        heading = "Download: Mappe";
        title = "Mappe <1>";
        subtitle = "Version 2";
        about = [];
        thanks = "Danke.";
        sections =
          [
            {
              heading = "";
              links = [];
              files =
                [
                  {
                    name = "mappe-a4.pdf";
                    label = "A4";
                    note = "In Originalgröße drucken.";
                    size = 1_400_000;
                  };
                ];
            };
          ];
        keep = "Behalte diese Seite.";
        public = None;
      }
  in
  List.for_all (Lfm_base.Text.contains page)
    [
      {|<meta name="robots" content="noindex, nofollow">|};
      {|<meta name="referrer" content="no-referrer">|};
      {|<a class="file" href="mappe-a4.pdf" download>A4 (1.4 MB)</a>|};
      "Mappe &lt;1&gt;";
      {|<html lang="de">|};
    ]

let%test "copy links come first, before the files" =
  let page =
    html
      {
        lang = "en";
        heading = "Download: Budget";
        title = "Budget";
        subtitle = "";
        about = [];
        thanks = "Thanks.";
        sections =
          [
            {
              heading = "";
              links =
                [
                  {
                    label = "Make my Google Sheets copy";
                    url = "https://docs.google.com/spreadsheets/d/x/copy";
                    note = "Opens Google Sheets.";
                  };
                ];
              files = [ { name = "budget-en.xlsx"; label = "Excel"; note = "Blank."; size = 9000 } ];
            };
          ];
        keep = "Keep this page.";
        public = None;
      }
  in
  match
    ( Lfm_base.Text.find page
        {|<a class="link" href="https://docs.google.com/spreadsheets/d/x/copy">|},
      Lfm_base.Text.find page {|<a class="file" href="budget-en.xlsx" download>|} )
  with
  | Some l, Some f -> l < f
  | _ -> false

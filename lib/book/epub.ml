open Lfm_base

type part = { title : string; body : string; kind : [ `Chapter of int | `Front | `Back ] }

type input = {
  lang : string;
  title : string;
  subtitle : string;
  author : string;
  publisher : string;
  isbn : string option;
  description : string;
  modified : string;
  parts : part list;
  images : (string * string) list;
  cover : string option;
  css : string;
  assets : (string * string) list;
  imprint : string list;
}

let esc = Lfm_lang.Markdown.Book.escape
let chapter_file n = Printf.sprintf "ch%02d.xhtml" n

let file_of i (p : part) =
  match p.kind with
  | `Chapter n -> chapter_file n
  | `Front | `Back -> Printf.sprintf "matter%02d.xhtml" (i + 1)

let words lang =
  match lang with
  | "de" -> ("Kapitel", "Inhalt", "Titelseite", "Beginn")
  | "fr" -> ("Chapitre", "Sommaire", "Page de titre", "Début")
  | "es" -> ("Capítulo", "Índice", "Portada", "Inicio")
  | "it" -> ("Capitolo", "Indice", "Frontespizio", "Inizio")
  | "nl" -> ("Hoofdstuk", "Inhoud", "Titelpagina", "Begin")
  | "pt" -> ("Capítulo", "Sumário", "Folha de rosto", "Início")
  | "pl" -> ("Rozdział", "Spis treści", "Strona tytułowa", "Początek")
  | _ -> ("Chapter", "Contents", "Title page", "Start")

let base_css =
  "body{margin:0 5%;line-height:1.5;font-family:serif;hyphens:auto;-webkit-hyphens:auto}\n\
   h1{font-size:1.6em;margin:3em 0 2em;text-align:center;line-height:1.25}\n\
   h1 \
   .label{display:block;font-size:.6em;font-weight:normal;letter-spacing:.08em;margin-bottom:.6em}\n\
   p{margin:0;text-indent:1.2em;text-align:justify}h1+p,hr+p,h2+p,h3+p,figure+p,blockquote+p,ul+p,ol+p{text-indent:0}\n\
   hr.scene{border:0;margin:1.2em 0;text-align:center}hr.scene:after{content:\"*\";}\n\
   figure{margin:1.5em 0;text-align:center}figure img{max-width:100%;max-height:75vh}\n\
   blockquote{margin:1em 1.5em;font-style:italic}.footnotes{margin-top:2em;font-size:.85em}\n\
   .title{text-align:center;margin-top:30%}.title h1{margin:0 0 .5em}.title \
   p{text-indent:0;text-align:center}\n"

let xhtml ~lang ~title ~body =
  Printf.sprintf
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
     <!DOCTYPE html>\n\
     <html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\" \
     xml:lang=\"%s\" lang=\"%s\">\n\
     <head>\n\
     <meta charset=\"UTF-8\"/>\n\
     <title>%s</title>\n\
     <link rel=\"stylesheet\" type=\"text/css\" href=\"../css/book.css\"/>\n\
     </head>\n\
     <body>\n\
     %s</body>\n\
     </html>\n"
    lang lang (esc title) body

let media name =
  match String.lowercase_ascii (Filename.extension name) with
  | ".jpg" | ".jpeg" -> "image/jpeg"
  | ".png" -> "image/png"
  | ".webp" -> "image/webp"
  | ".svg" -> "image/svg+xml"
  | ".gif" -> "image/gif"
  | ".ttf" -> "font/ttf"
  | ".otf" -> "font/otf"
  | ".woff" -> "font/woff"
  | ".woff2" -> "font/woff2"
  | ".txt" -> "text/plain"
  | _ -> "application/octet-stream"

(* A stable identifier: the same title and author give the same book. *)
let uuid title author =
  let h = Digest.to_hex (Digest.string ("lfm-book\x00" ^ title ^ "\x00" ^ author)) in
  Printf.sprintf "%s-%s-5%s-a%s-%s" (String.sub h 0 8) (String.sub h 8 4) (String.sub h 13 3)
    (String.sub h 17 3) (String.sub h 20 12)

let ids_in body =
  let rec go i acc =
    match Text.find ~from:i body " id=\"" with
    | None -> acc
    | Some j -> (
        let s = j + 5 in
        match String.index_from_opt body s '"' with
        | Some e -> go e (String.sub body s (e - s) :: acc)
        | None -> acc)
  in
  go 0 []

let attrs name body =
  let key = " " ^ name ^ "=\"" in
  let rec go i acc =
    match Text.find ~from:i body key with
    | None -> List.rev acc
    | Some j -> (
        let s = j + String.length key in
        match String.index_from_opt body s '"' with
        | Some e -> go e (String.sub body s (e - s) :: acc)
        | None -> List.rev acc)
  in
  go 0 []

(* An element's attribute in a tag's text: [attr "href" "<item id=\"a\" href=\"b\"/>"]. *)
let attr name tag = match attrs name tag with v :: _ -> Some v | [] -> None

(* Each element [<name ...>] in a text, as its tag's text. *)
let elements name text =
  let opening = "<" ^ name ^ " " in
  let rec go i acc =
    match Text.find ~from:i text opening with
    | None -> List.rev acc
    | Some j -> (
        match String.index_from_opt text j '>' with
        | Some e -> go e (String.sub text j (e - j + 1) :: acc)
        | None -> List.rev acc)
  in
  go 0 []

(* What a stylesheet loads: each url(...) target as written, quotes removed, data: URLs left out. *)
let css_urls css =
  let rec go i acc =
    match Text.find ~from:i css "url(" with
    | None -> List.rev acc
    | Some j -> (
        let s = j + 4 in
        match String.index_from_opt css s ')' with
        | None -> List.rev acc
        | Some e ->
            let u = String.trim (String.sub css s (e - s)) in
            let n = String.length u in
            let u =
              if n >= 2 && (u.[0] = '"' || u.[0] = '\'') && u.[n - 1] = u.[0] then
                String.sub u 1 (n - 2)
              else u
            in
            go e (if String.starts_with ~prefix:"data:" u then acc else u :: acc))
  in
  go 0 []

let is_font name = String.starts_with ~prefix:"font/" (media name)

(* The package as EPUBCheck reads it, keyed to its message IDs: the mimetype first and exact
   (PKG-006, PKG-007), the container naming the package (RSC-001), every manifest item a file
   (RSC-001) and named once (RSC-005), every spine item in the manifest (OPF-049), one navigation
   document with a table of contents (RSC-005), no file in the package the manifest does not name
   (OPF-003), every image the type it is declared (OPF-029) and one a reading system shows
   (RSC-032); and the accessibility metadata, under Ace's rule names. [files]: the package's files
   in order, by path. *)
let package files =
  let problems = ref [] in
  let problem s = problems := s :: !problems in
  (match files with
  | ("mimetype", m) :: _ ->
      if m <> "application/epub+zip" then
        problem "PKG-007: the mimetype file holds something other than application/epub+zip."
  | _ -> problem "PKG-006: the mimetype file is not the package's first file.");
  let root = "OEBPS/" in
  let opf_path = root ^ "content.opf" in
  (match List.assoc_opt "META-INF/container.xml" files with
  | Some c when Text.contains c ("full-path=\"" ^ opf_path ^ "\"") -> ()
  | _ -> problem (Printf.sprintf "RSC-001: META-INF/container.xml does not name %s." opf_path));
  (match List.assoc_opt opf_path files with
  | None -> problem (Printf.sprintf "RSC-001: the package document %s is missing." opf_path)
  | Some opf ->
      let items =
        List.filter_map
          (fun tag ->
            match (attr "id" tag, attr "href" tag) with
            | Some id, Some href -> Some (id, href, tag)
            | _ -> None)
          (elements "item" opf)
      in
      let ids = List.map (fun (id, _, _) -> id) items in
      let rec dup = function
        | a :: (b :: _ as r) ->
            if a = b then problem (Printf.sprintf "RSC-005: the manifest names the id %s twice." a);
            dup r
        | _ -> ()
      in
      dup (List.sort compare ids);
      (* What [esc] wrote, read back: &amp; last, so "&amp;lt;" stays "&lt;". *)
      let unescape h =
        List.fold_left
          (fun h (sub, by) -> Text.replace_all h ~sub ~by)
          h
          [ ("&lt;", "<"); ("&gt;", ">"); ("&quot;", "\""); ("&amp;", "&") ]
      in
      List.iter
        (fun (_, href, _) ->
          if not (List.mem_assoc (root ^ unescape href) files) then
            problem
              (Printf.sprintf "RSC-001: the manifest names %s, which is not in the package." href))
        items;
      List.iter
        (fun tag ->
          match attr "idref" tag with
          | Some idref when not (List.mem idref ids) ->
              problem
                (Printf.sprintf "OPF-049: the spine names %s, which is not in the manifest." idref)
          | _ -> ())
        (elements "itemref" opf);
      (match
         List.filter
           (fun (_, _, tag) ->
             match attr "properties" tag with
             | Some p -> List.mem "nav" (String.split_on_char ' ' p)
             | None -> false)
           items
       with
      | [ (_, href, _) ] -> (
          match List.assoc_opt (root ^ unescape href) files with
          | Some nav when Text.contains nav "epub:type=\"toc\"" -> ()
          | Some _ -> problem "RSC-005: the navigation document has no toc nav."
          | None -> ())
      | _ -> problem "RSC-005: the manifest does not name exactly one navigation document.");
      (* OPF-029: an image's bytes are the media type the manifest declares. *)
      let looks_like media b =
        let starts p = String.starts_with ~prefix:p b in
        match media with
        | "image/jpeg" -> starts "\xff\xd8"
        | "image/png" -> starts "\x89PNG"
        | "image/gif" -> starts "GIF87a" || starts "GIF89a"
        | "image/webp" -> String.length b >= 12 && starts "RIFF" && String.sub b 8 4 = "WEBP"
        | "image/svg+xml" -> Text.contains b "<svg"
        | "font/ttf" -> starts "\x00\x01\x00\x00" || starts "true"
        | "font/otf" -> starts "OTTO"
        | "font/woff" -> starts "wOFF"
        | "font/woff2" -> starts "wOF2"
        | _ -> true
      in
      List.iter
        (fun (_, href, tag) ->
          match (attr "media-type" tag, List.assoc_opt (root ^ unescape href) files) with
          | Some "application/octet-stream", Some _ ->
              problem
                (Printf.sprintf
                   "RSC-032: %s is no type a reading system shows; use JPEG, PNG, WebP, GIF or \
                    SVG, or for a font TTF, OTF, WOFF or WOFF2."
                   href)
          | Some media, Some bytes when not (looks_like media bytes) ->
              problem
                (Printf.sprintf "OPF-029: %s is not the %s its name says; save it again as one."
                   href media)
          | _ -> ())
        items;
      (* The accessibility metadata EPUB Accessibility 1.1 asks for, under the rule names of DAISY's
         Ace checker: stores and the European Accessibility Act read it. *)
      List.iter
        (fun (rule, property) ->
          if not (Text.contains opf (Printf.sprintf "property=\"%s\"" property)) then
            problem (Printf.sprintf "%s: the package has no %s." rule property))
        [
          ("metadata-accessmode", "schema:accessMode");
          ("metadata-accessmodesufficient", "schema:accessModeSufficient");
          ("metadata-accessibilityfeature", "schema:accessibilityFeature");
          ("metadata-accessibilityhazard", "schema:accessibilityHazard");
          ("metadata-accessibilitysummary", "schema:accessibilitySummary");
        ];
      let declared = List.map (fun (_, href, _) -> root ^ unescape href) items in
      List.iter
        (fun (path, _) ->
          if
            path <> "mimetype"
            && (not (String.starts_with ~prefix:"META-INF/" path))
            && path <> opf_path
            && not (List.mem path declared)
          then
            problem (Printf.sprintf "OPF-003: %s is in the package but not in the manifest." path))
        files);
  List.rev !problems

(* The package's own problems (its files, manifest and spine), which lfm writes, against the
   chapters' (RSC-005, RSC-007, RSC-012 from {!write}'s reading of the XHTML). *)
let ours p =
  (not (String.starts_with ~prefix:"OPF-029" p || String.starts_with ~prefix:"RSC-032" p))
  && List.exists
       (fun prefix -> String.starts_with ~prefix p)
       [ "PKG-"; "OPF-"; "RSC-001"; "metadata-" ]

let write (t : input) =
  let label, contents, title_page, start = words t.lang in
  let files = List.mapi (fun i p -> (file_of i p, p)) t.parts in
  (* Links to chapter Markdown become links to their XHTML: [href="07.md] (and its #fragment) to
     chapter 7's file. One pass over each body: the number after [href="] names at most one
     chapter, the first part with that number. *)
  let chapters = Hashtbl.create 64 in
  List.iter
    (fun (f, (p : part)) ->
      match p.kind with
      | `Chapter n ->
          let key = Printf.sprintf "%02d" n in
          if not (Hashtbl.mem chapters key) then Hashtbl.add chapters key f
      | `Front | `Back -> ())
    files;
  let rewrite body =
    let n = String.length body in
    let b = Buffer.create (n + 256) in
    let rec go from last =
      match Text.find ~from body "href=\"" with
      | None -> last
      | Some j ->
          let s = j + 6 in
          let e = ref s in
          while !e < n && match body.[!e] with '0' .. '9' | '-' -> true | _ -> false do
            incr e
          done;
          if !e > s && Text.at body !e ".md" then
            match Hashtbl.find_opt chapters (String.sub body s (!e - s)) with
            | Some f ->
                Buffer.add_substring b body last (s - last);
                Buffer.add_string b f;
                go (!e + 3) (!e + 3)
            | None -> go s last
          else go s last
    in
    let last = go 0 0 in
    if last = 0 then body
    else (
      Buffer.add_substring b body last (n - last);
      Buffer.contents b)
  in
  let parts =
    List.map
      (fun (f, (p : part)) ->
        let head =
          match p.kind with
          | `Chapter n ->
              Printf.sprintf "<h1 id=\"title\"><span class=\"label\">%s %d</span>%s</h1>\n"
                (esc label) n (esc p.title)
          | `Front | `Back -> Printf.sprintf "<h1 id=\"title\">%s</h1>\n" (esc p.title)
        in
        let typ =
          match p.kind with
          | `Chapter _ -> "chapter"
          | `Front -> "frontmatter"
          | `Back -> "backmatter"
        in
        let body =
          Printf.sprintf "<section epub:type=\"%s\" aria-labelledby=\"title\">\n%s%s</section>\n"
            typ head (rewrite p.body)
        in
        (f, p, body))
      files
  in
  (* The checks a store's EPUBCheck would make. *)
  let problems = ref [] in
  let problem s = problems := s :: !problems in
  let image_names = List.map fst t.images in
  List.iter
    (fun (f, _, body) ->
      List.iter
        (fun src ->
          if
            not
              (List.mem (Filename.basename src) image_names
              && String.starts_with ~prefix:"../images/" src)
          then
            problem
              (Printf.sprintf "RSC-007: %s shows %s, which is not in the book's images/." f src))
        (attrs "src" body);
      let ids = ids_in body in
      List.iter
        (fun href ->
          if String.starts_with ~prefix:"#" href then (
            if not (List.mem (String.sub href 1 (String.length href - 1)) ids) then
              problem (Printf.sprintf "RSC-012: %s links to %s, which it does not define." f href))
          else if Filename.check_suffix href ".md" then
            problem
              (Printf.sprintf "RSC-007: %s links to %s, which is not a chapter of the book." f href)
          else if
            not
              (String.contains href ':'
              || List.exists (fun (g, _, _) -> String.starts_with ~prefix:g href) parts)
          then
            problem
              (Printf.sprintf "RSC-007: %s links to %s, which the book does not contain." f href))
        (attrs "href" body);
      let sorted = List.sort compare ids in
      let rec dup = function
        | a :: (b :: _ as r) ->
            if a = b then problem (Printf.sprintf "RSC-005: %s defines the id %s twice." f a);
            dup r
        | _ -> ()
      in
      dup sorted)
    parts;
  (match t.cover with
  | Some c when not (List.mem c image_names) ->
      problem (Printf.sprintf "RSC-007: the cover %s is not in images/." c)
  | _ -> ());
  (* The stylesheet's fonts and images travel with it, inside the book: a reading system loads
     nothing from the web for them. *)
  List.iter
    (fun (path, _) ->
      if
        path = ""
        || path.[0] = '/'
        || String.contains path '\\'
        || List.mem ".." (String.split_on_char '/' path)
      then problem (Printf.sprintf "RSC-007: book.css loads %s, outside the book's folder." path))
    t.assets;
  List.iter
    (fun u ->
      if not (List.mem_assoc u t.assets) then
        problem (Printf.sprintf "RSC-007: book.css loads %s, which is not in the book's folder." u))
    (css_urls t.css);
  if t.parts = [] then problem "RSC-005: the book has no chapters.";
  match !problems with
  | _ :: _ as ps -> Error (List.rev ps)
  | [] -> (
      let id = uuid t.title t.author in
      let copyright_xhtml =
        xhtml ~lang:t.lang ~title:t.title
          ~body:
            (Printf.sprintf
               "<section epub:type=\"copyright-page\" aria-label=\"Copyright\">\n%s</section>\n"
               (String.concat ""
                  (List.map (fun l -> Printf.sprintf "<p>%s</p>\n" (esc l)) t.imprint)))
      in
      let title_xhtml =
        xhtml ~lang:t.lang ~title:t.title
          ~body:
            (Printf.sprintf
               "<section epub:type=\"titlepage\" class=\"title\" aria-label=\"%s\">\n\
                <h1>%s</h1>\n\
                %s<p>%s</p>\n\
                %s</section>\n"
               (esc title_page) (esc t.title)
               (if t.subtitle = "" then "" else Printf.sprintf "<p>%s</p>\n" (esc t.subtitle))
               (esc t.author)
               (if t.publisher = "" then "" else Printf.sprintf "<p>%s</p>\n" (esc t.publisher)))
      in
      let first = match parts with (f, _, _) :: _ -> f | [] -> "title.xhtml" in
      let entry (p : part) =
        match p.kind with
        | `Chapter n -> Printf.sprintf "%s %d: %s" label n p.title
        | `Front | `Back -> p.title
      in
      let nav =
        xhtml ~lang:t.lang ~title:contents
          ~body:
            (Printf.sprintf
               "<nav epub:type=\"toc\" id=\"toc\" role=\"doc-toc\">\n\
                <h1>%s</h1>\n\
                <ol>\n\
                %s</ol>\n\
                </nav>\n\
                <nav epub:type=\"landmarks\" hidden=\"hidden\">\n\
                <ol>\n\
                <li><a epub:type=\"titlepage\" href=\"title.xhtml\">%s</a></li>\n\
                <li><a epub:type=\"bodymatter\" href=\"%s\">%s</a></li>\n\
                </ol>\n\
                </nav>\n"
               (esc contents)
               (String.concat ""
                  (List.map
                     (fun (f, p, _) ->
                       Printf.sprintf "<li><a href=\"%s\">%s</a></li>\n" f (esc (entry p)))
                     parts))
               (esc title_page) first (esc start))
      in
      let identifier =
        match t.isbn with Some i -> "urn:isbn:" ^ esc i | None -> "urn:uuid:" ^ id
      in
      (* EPUB 2's table of contents, for the reading systems and converters that read no nav. *)
      let ncx =
        Printf.sprintf
          "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
           <ncx xmlns=\"http://www.daisy.org/z3986/2005/ncx/\" version=\"2005-1\" xml:lang=\"%s\">\n\
           <head>\n\
           <meta name=\"dtb:uid\" content=\"%s\"/>\n\
           <meta name=\"dtb:depth\" content=\"1\"/>\n\
           <meta name=\"dtb:totalPageCount\" content=\"0\"/>\n\
           <meta name=\"dtb:maxPageNumber\" content=\"0\"/>\n\
           </head>\n\
           <docTitle><text>%s</text></docTitle>\n\
           <navMap>\n\
           %s</navMap>\n\
           </ncx>\n"
          t.lang identifier (esc t.title)
          (String.concat ""
             (List.mapi
                (fun i (f, p, _) ->
                  Printf.sprintf
                    "<navPoint id=\"n%d\" \
                     playOrder=\"%d\"><navLabel><text>%s</text></navLabel><content \
                     src=\"text/%s\"/></navPoint>\n"
                    (i + 1) (i + 1)
                    (esc (entry p))
                    f)
                parts))
      in
      let fonts = List.exists (fun (n, _) -> is_font n) t.assets in
      let manifest =
        String.concat ""
          ([
             "<item id=\"nav\" href=\"text/nav.xhtml\" media-type=\"application/xhtml+xml\" \
              properties=\"nav\"/>\n";
             "<item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>\n";
             "<item id=\"css\" href=\"css/book.css\" media-type=\"text/css\"/>\n";
             "<item id=\"title\" href=\"text/title.xhtml\" media-type=\"application/xhtml+xml\"/>\n";
             "<item id=\"copyright\" href=\"text/copyright.xhtml\" \
              media-type=\"application/xhtml+xml\"/>\n";
           ]
          @ List.mapi
              (fun i (f, _, _) ->
                Printf.sprintf
                  "<item id=\"p%d\" href=\"text/%s\" media-type=\"application/xhtml+xml\"/>\n" i f)
              parts
          @ List.mapi
              (fun i (n, _) ->
                Printf.sprintf "<item id=\"img%d\" href=\"images/%s\" media-type=\"%s\"%s/>\n" i
                  (esc n) (media n)
                  (if Some n = t.cover then " properties=\"cover-image\"" else ""))
              t.images
          @ List.mapi
              (fun i (n, _) ->
                Printf.sprintf "<item id=\"a%d\" href=\"css/%s\" media-type=\"%s\"/>\n" i (esc n)
                  (media n))
              t.assets)
      in
      let spine =
        "<itemref idref=\"title\"/>\n<itemref idref=\"nav\"/>\n"
        ^ String.concat ""
            (List.mapi (fun i _ -> Printf.sprintf "<itemref idref=\"p%d\"/>\n" i) parts)
        (* The copyright page closes the book, as in most ebooks: the sample opens on the story. *)
        ^ "<itemref idref=\"copyright\"/>\n"
      in
      let opf =
        Printf.sprintf
          "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
           <package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\" \
           unique-identifier=\"id\" xml:lang=\"%s\"%s>\n\
           <metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\">\n\
           <dc:identifier id=\"id\">%s</dc:identifier>\n\
           <dc:title>%s</dc:title>\n\
           <dc:language>%s</dc:language>\n\
           <dc:creator>%s</dc:creator>\n\
           %s%s<meta property=\"dcterms:modified\">%s</meta>\n\
           <meta property=\"schema:accessMode\">textual</meta>\n\
           <meta property=\"schema:accessModeSufficient\">textual</meta>\n\
           <meta property=\"schema:accessibilityFeature\">tableOfContents</meta>\n\
           <meta property=\"schema:accessibilityFeature\">readingOrder</meta>\n\
           <meta property=\"schema:accessibilityFeature\">structuralNavigation</meta>\n\
           <meta property=\"schema:accessibilityHazard\">none</meta>\n\
           <meta property=\"schema:accessibilitySummary\">%s</meta>\n\
           <link rel=\"dcterms:conformsTo\" \
           href=\"http://www.idpf.org/epub/a11y/accessibility-epub33.html#wcag-aa\"/>\n\
           %s%s</metadata>\n\
           <manifest>\n\
           %s</manifest>\n\
           <spine toc=\"ncx\">\n\
           %s</spine>\n\
           </package>\n"
          t.lang
          (* Apple Books sets a book in its own fonts only when the book asks for it. *)
          (if fonts then
             " prefix=\"ibooks: \
              http://vocabulary.itunes.apple.com/rdf/ibooks/vocabulary-extensions-1.0/\""
           else "")
          identifier (esc t.title) t.lang (esc t.author)
          (if t.publisher = "" then ""
           else Printf.sprintf "<dc:publisher>%s</dc:publisher>\n" (esc t.publisher))
          (if t.description = "" then ""
           else Printf.sprintf "<dc:description>%s</dc:description>\n" (esc t.description))
          t.modified
          "Text in reading order with a navigable table of contents and headings; images carry \
           text alternatives."
          (match t.cover with
          | Some c ->
              Printf.sprintf "<meta name=\"cover\" content=\"img%d\"/>\n"
                (let rec idx i = function
                   | [] -> 0
                   | (n, _) :: r -> if n = c then i else idx (i + 1) r
                 in
                 idx 0 t.images)
          | None -> "")
          (if fonts then "<meta property=\"ibooks:specified-fonts\">true</meta>\n" else "")
          manifest spine
      in
      let container =
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
         <container version=\"1.0\" xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\">\n\
         <rootfiles>\n\
         <rootfile full-path=\"OEBPS/content.opf\" media-type=\"application/oebps-package+xml\"/>\n\
         </rootfiles>\n\
         </container>\n"
      in
      let files =
        [
          ("mimetype", "application/epub+zip");
          ("META-INF/container.xml", container);
          ("OEBPS/content.opf", opf);
          ("OEBPS/toc.ncx", ncx);
          ("OEBPS/css/book.css", base_css ^ t.css);
          ("OEBPS/text/nav.xhtml", nav);
          ("OEBPS/text/title.xhtml", title_xhtml);
          ("OEBPS/text/copyright.xhtml", copyright_xhtml);
        ]
        @ List.map
            (fun (f, (p : part), body) ->
              ("OEBPS/text/" ^ f, xhtml ~lang:t.lang ~title:p.title ~body))
            parts
        @ List.map (fun (n, data) -> ("OEBPS/images/" ^ n, data)) t.images
        @ List.map (fun (n, data) -> ("OEBPS/css/" ^ n, data)) t.assets
      in
      match package files with [] -> Ok (Lfm_native.Deflate.ordered files) | ps -> Error ps)

(* ── Tests ── *)

let%fixture book ?(images = []) parts =
  {
    imprint = [ "\xc2\xa9 2026 A. Autorin" ];
    assets = [];
    lang = "de";
    title = "Die Probe & mehr";
    subtitle = "Ein Test";
    author = "A. Autorin";
    publisher = "";
    isbn = None;
    description = "Kurz.";
    modified = "2026-12-12T00:00:00Z";
    css = "";
    images;
    cover = None;
    parts =
      List.mapi
        (fun i src ->
          let m = Lfm_lang.Markdown.Book.render ~lang:"de" src in
          { title = m.title; body = m.body; kind = `Chapter (i + 1) })
        parts;
  }

let%test
    "an EPUB: mimetype first and stored, every XHTML well-formed, the same bytes twice, the \
     copyright page last [budget 400ms: unzip and xmllint processes]" =
  let b =
    book
      ~images:[ ("map.png", "\x89PNG") ]
      [
        "# Eins\n\n\
         \"Ja\", sagte sie[^1]. Weiter in [zwei](02.md).\n\n\
         ![Karte](../images/map.png)\n\n\
         [^1]: Fußnote.";
        "# Zwei\n\nEnde & aus.";
      ]
  in
  match (write b, write b) with
  | Ok z, Ok z' ->
      z = z'
      && String.sub z 30 28 = "mimetypeapplication/epub+zip"
      && Lfm_testkit.with_temp_dir "epub" (fun d ->
          let f = Filename.concat d "b.epub" in
          Fs.write_atomic f z;
          Sys.command (Printf.sprintf "cd %s && unzip -q b.epub -d x" (Filename.quote d)) = 0
          && Sys.command
               (Printf.sprintf
                  "xmllint --noout %s/x/OEBPS/text/*.xhtml %s/x/OEBPS/content.opf 2>/dev/null"
                  (Filename.quote d) (Filename.quote d))
             = 0
          &&
          match Fs.read (Filename.concat d "x/OEBPS/content.opf") with
          | Some opf ->
              let at sub = Option.value ~default:(-1) (Text.find opf sub) in
              at "idref=\"p1\"" > at "idref=\"nav\"" && at "idref=\"copyright\"" > at "idref=\"p1\""
          | None -> false)
  | _ -> false

let%test "a missing image, a link to no chapter and a dangling footnote are problems, not a file" =
  match write (book [ "# Eins\n\n![x](../images/none.png) [drei](03.md) und[^9]." ]) with
  | Ok _ -> false
  | Error ps ->
      List.exists (fun p -> Text.contains p "none.png" && String.starts_with ~prefix:"RSC-007" p) ps
      && List.exists (fun p -> Text.contains p "03.md" && String.starts_with ~prefix:"RSC-007" p) ps
      && List.exists (fun p -> Text.contains p "#fn-9" && String.starts_with ~prefix:"RSC-012" p) ps

let%test
    "the package is checked as EPUBCheck reads it: each problem under its message ID, images by \
     their bytes, the accessibility metadata under Ace's names" =
  let a11y =
    String.concat ""
      (List.map
         (fun p -> Printf.sprintf "<meta property=\"schema:%s\">x</meta>" p)
         [
           "accessMode";
           "accessModeSufficient";
           "accessibilityFeature";
           "accessibilityHazard";
           "accessibilitySummary";
         ])
  in
  let opf ?(meta = a11y) manifest spine =
    Printf.sprintf
      "<package><metadata>%s</metadata><manifest>\n%s</manifest><spine>%s</spine></package>" meta
      manifest spine
  in
  let item ?(props = "") ?(media = "x") id href =
    Printf.sprintf "<item id=\"%s\" href=\"%s\" media-type=\"%s\"%s/>\n" id href media
      (if props = "" then "" else Printf.sprintf " properties=\"%s\"" props)
  in
  let container = "<rootfile full-path=\"OEBPS/content.opf\"/>" in
  let nav = "<nav epub:type=\"toc\"></nav>" in
  let ok =
    [
      ("mimetype", "application/epub+zip");
      ("META-INF/container.xml", container);
      ( "OEBPS/content.opf",
        opf
          (item ~props:"nav" "nav" "text/nav.xhtml" ^ item "a" "text/a&amp;b.xhtml")
          "<itemref idref=\"a\"/>" );
      ("OEBPS/text/nav.xhtml", nav);
      ("OEBPS/text/a&b.xhtml", "");
    ]
  in
  let ids files = List.map (fun p -> String.sub p 0 7) (package files) in
  ids ok = []
  && ids (List.tl ok) = [ "PKG-006" ]
  && ids
       [
         ("mimetype", "application/epub+zip");
         ("META-INF/container.xml", container);
         ( "OEBPS/content.opf",
           opf
             (item "nav" "text/nav.xhtml" ^ item "a" "text/gone.xhtml" ^ item "a" "text/a.xhtml")
             "<itemref idref=\"b\"/>" );
         ("OEBPS/text/nav.xhtml", nav);
         ("OEBPS/text/a.xhtml", "");
         ("OEBPS/stray.css", "");
       ]
     = [ "RSC-005"; "RSC-001"; "OPF-049"; "RSC-005"; "OPF-003" ]
  && ids
       [
         ("mimetype", "text/plain");
         ("META-INF/container.xml", "");
         ( "OEBPS/content.opf",
           opf (item ~props:"nav" "nav" "text/nav.xhtml") "<itemref idref=\"nav\"/>" );
         ("OEBPS/text/nav.xhtml", "<nav epub:type=\"landmarks\"></nav>");
       ]
     = [ "PKG-007"; "RSC-001"; "RSC-005" ]
  &&
  let nav_item = item ~props:"nav" "nav" "text/nav.xhtml" in
  let with_ manifest files meta =
    [
      ("mimetype", "application/epub+zip");
      ("META-INF/container.xml", container);
      ("OEBPS/content.opf", opf ~meta (nav_item ^ manifest) "<itemref idref=\"nav\"/>");
      ("OEBPS/text/nav.xhtml", nav);
    ]
    @ files
  in
  package
    (with_
       (item ~media:"image/png" "i" "images/a.png"
       ^ item ~media:"image/jpeg" "j" "images/b.jpg"
       ^ item ~media:"application/octet-stream" "k" "images/c.tif"
       ^ item ~media:"font/woff2" "f" "css/f.woff2"
       ^ item ~media:"font/ttf" "g" "css/g.ttf")
       [
         ("OEBPS/images/a.png", "\xff\xd8\xffjpeg");
         ("OEBPS/images/b.jpg", "\xff\xd8\xff");
         ("OEBPS/images/c.tif", "II*");
         ("OEBPS/css/f.woff2", "wOFF");
         ("OEBPS/css/g.ttf", "\x00\x01\x00\x00");
       ]
       a11y)
  = [
      "OPF-029: images/a.png is not the image/png its name says; save it again as one.";
      "RSC-032: images/c.tif is no type a reading system shows; use JPEG, PNG, WebP, GIF or SVG, \
       or for a font TTF, OTF, WOFF or WOFF2.";
      "OPF-029: css/f.woff2 is not the font/woff2 its name says; save it again as one.";
    ]
  && package (with_ "" [] "<meta property=\"schema:accessMode\">textual</meta>")
     = [
         "metadata-accessmodesufficient: the package has no schema:accessModeSufficient.";
         "metadata-accessibilityfeature: the package has no schema:accessibilityFeature.";
         "metadata-accessibilityhazard: the package has no schema:accessibilityHazard.";
         "metadata-accessibilitysummary: the package has no schema:accessibilitySummary.";
       ]
  && (not (ours "OPF-029: x"))
  && ours "metadata-accessmode: x"

let%test "a written book's package has no problem, its images and cover included" =
  match
    write
      {
        (book ~images:[ ("a & b.png", "\x89PNG"); ("cover.jpg", "\xff\xd8") ] [ "# Eins\n\nText." ]) with
        cover = Some "cover.jpg";
      }
  with
  | Ok _ -> true
  | Error ps ->
      List.iter print_endline ps;
      false

let%prop
    "never raises on any chapters; an EPUB is a zip with its mimetype first, a refusal names \
     EPUBCheck IDs [budget 400ms: 200 generated books]" =
  let pieces =
    [
      "# ";
      "## ";
      "\n\n";
      "\n";
      "![a](../images/a.png)";
      "![b](../images/none.png)";
      "[next](02.md)";
      "[far](09.md)";
      "[here](#fn-1)";
      "[web](https://example.org/x)";
      "[^1]";
      "[^1]: note";
      "&";
      "<";
      "\"";
      "*em*";
      "> ";
      "- ";
      "***";
      "<!-- x -->";
      " id=\"x\"";
      "\xc3";
    ]
  in
  let md =
    QCheck2.Gen.(
      map (String.concat "")
        (list_size (int_range 0 30) (oneof [ oneof_list pieces; string_small ])))
  in
  let gen = QCheck2.Gen.(pair string_small (list_size (int_range 0 4) md)) in
  let id p =
    String.length p > 8
    && String.for_all (fun c -> c >= 'A' && c <= 'Z') (String.sub p 0 3)
    && p.[3] = '-'
    && String.for_all (fun c -> c >= '0' && c <= '9') (String.sub p 4 3)
    && String.sub p 7 2 = ": "
  in
  Fennec_hunt_prop.forall ~count:200 gen (fun (title, chapters) ->
      let b = book ~images:[ ("a.png", "\x89PNG") ] chapters in
      match write { b with title; cover = Some "a.png" } with
      | Ok z -> String.length z > 58 && String.sub z 30 28 = "mimetypeapplication/epub+zip"
      | Error ps -> ps <> [] && List.for_all id ps)

let%fixture unzip z =
  match Zip.read z with
  | Ok hs ->
      List.filter_map
        (fun (h : Zip.header) ->
          Result.to_option (Zip.contents h) |> Option.map (fun c -> (h.name, c)))
        hs
  | Error _ -> []

let%test "a link to a chapter's Markdown opens its file, fragment kept, at any chapter number" =
  let part n body = { title = "T"; body; kind = `Chapter n } in
  let with_links links =
    {
      (book []) with
      parts =
        [
          part 1
            (String.concat " " (List.map (Printf.sprintf "<p><a href=\"%s\">x</a></p>\n") links));
          part 2 "<p>B.</p>\n";
          part 100 "<p>C.</p>\n";
        ];
    }
  in
  (match write (with_links [ "02.md#top"; "100.md"; "https://example.org/02.md#x" ]) with
    | Error _ -> false
    | Ok z ->
        let ch1 = Option.value (List.assoc_opt "OEBPS/text/ch01.xhtml" (unzip z)) ~default:"" in
        Text.contains ch1 "href=\"ch02.xhtml#top\""
        && Text.contains ch1 "href=\"ch100.xhtml\""
        && Text.contains ch1 "href=\"https://example.org/02.md#x\"")
  &&
  match write (with_links [ "002.md" ]) with
  | Ok _ -> false
  | Error ps ->
      List.exists (fun p -> String.starts_with ~prefix:"RSC-007" p && Text.contains p "002.md") ps

let%test "an NCX names every chapter in reading order, for reading systems that read no nav" =
  match write (book [ "# Eins\n\nA."; "# Zwei & drei\n\nB." ]) with
  | Error _ -> false
  | Ok z ->
      let files = unzip z in
      let ncx = Option.value (List.assoc_opt "OEBPS/toc.ncx" files) ~default:"" in
      let opf = Option.value (List.assoc_opt "OEBPS/content.opf" files) ~default:"" in
      let at sub = Option.value ~default:(-1) (Text.find ncx sub) in
      Text.contains opf "<spine toc=\"ncx\">"
      && Text.contains opf "media-type=\"application/x-dtbncx+xml\""
      && at "Kapitel 1: Eins" >= 0
      && at "Kapitel 2: Zwei &amp; drei" > at "Kapitel 1: Eins"
      && Text.contains ncx "playOrder=\"2\""
      && Text.contains ncx "src=\"text/"
      && Text.contains ncx "<meta name=\"dtb:uid\" content=\"urn:uuid:"
      && package files = []

let%test "fonts the CSS loads travel in the book, declared as fonts and marked for Apple Books" =
  let b =
    {
      (book [ "# Eins\n\nA." ]) with
      css = "@font-face{font-family:\"X\";src:url(fonts/x.ttf)}";
      assets = [ ("fonts/x.ttf", "\x00\x01\x00\x00rest") ];
    }
  in
  match write b with
  | Error _ -> false
  | Ok z ->
      let files = unzip z in
      let opf = Option.value (List.assoc_opt "OEBPS/content.opf" files) ~default:"" in
      List.mem_assoc "OEBPS/css/fonts/x.ttf" files
      && Text.contains opf "href=\"css/fonts/x.ttf\" media-type=\"font/ttf\""
      && Text.contains opf "<meta property=\"ibooks:specified-fonts\">true</meta>"
      && Text.contains opf "prefix=\"ibooks: "
      && package files = []

let%test
    "a book without fonts of its own declares none; CSS that loads from outside the book is a \
     problem" =
  (match write (book [ "# Eins\n\nA." ]) with
    | Ok z -> not (Text.contains (List.assoc "OEBPS/content.opf" (unzip z)) "ibooks")
    | Error _ -> false)
  && (match write { (book [ "# Eins\n\nA." ]) with css = "body{background:url('paper.png')}" } with
    | Error ps ->
        List.exists (fun p -> String.starts_with ~prefix:"RSC-007: book.css loads paper.png" p) ps
    | Ok _ -> false)
  && (match
        write
          {
            (book [ "# Eins\n\nA." ]) with
            css = "a{}";
            assets = [ ("../x.ttf", "\x00\x01\x00\x00") ];
          }
      with
    | Error ps -> List.exists (fun p -> Text.contains p "outside the book's folder") ps
    | Ok _ -> false)
  && css_urls
       "a{src:url( \"a b.ttf\" )} b{background:url(data:image/png;base64,xx)} c{x:url(y.woff2)}"
     = [ "a b.ttf"; "y.woff2" ]
  && package [ ("mimetype", "application/epub+zip") ] <> []

type t = {
  heading : string;
  thanks : string;
  keep : string;
  print_note : string;
  digital_note : string;
  page : string;
  pages : string;
  included : string;
  sizes_line : string;
  pages_per_file : string;
  links_checked : string;
  to_cut : string;
}

let en =
  {
    heading = "Download: %s";
    thanks = "Thank you for your order. Download the files for your paper size:";
    keep = "Keep this page: updated versions appear here at the same address.";
    print_note = "Print at 100% (actual size).";
    digital_note =
      "For note apps such as GoodNotes or Notability; open in read-only mode to use the links.";
    page = "page";
    pages = "pages";
    included = "Everything included: %d pages";
    sizes_line = "%d pages in every file";
    pages_per_file = "%d pages per file, in %s";
    links_checked = "%d internal links, every one checked";
    to_cut = "%d pages to cut out";
  }

let de =
  {
    heading = "Download: %s";
    thanks = "Danke für deine Bestellung. Lade die Dateien für dein Papierformat herunter:";
    keep = "Behalte diese Seite: Neue Versionen erscheinen unter derselben Adresse.";
    print_note = "In Originalgröße (100 %) drucken.";
    digital_note =
      "Für Notiz-Apps wie GoodNotes oder Notability; im Lesemodus öffnen, damit die Links \
       funktionieren.";
    page = "Seite";
    pages = "Seiten";
    included = "Alles dabei: %d Seiten";
    sizes_line = "%d Seiten in jeder Datei";
    pages_per_file = "%d Seiten pro Datei, in %s";
    links_checked = "%d interne Links, jeder einzelne geprüft";
    to_cut = "%d Seiten zum Ausschneiden";
  }

let fr =
  {
    heading = "Téléchargement : %s";
    thanks = "Merci pour votre commande. Téléchargez les fichiers de votre format de papier :";
    keep = "Gardez cette page : les mises à jour paraissent à la même adresse.";
    print_note = "Imprimer à 100 % (taille réelle).";
    digital_note =
      "Pour les applications de notes comme GoodNotes ou Notability ; ouvrez en lecture seule pour \
       utiliser les liens.";
    page = "page";
    pages = "pages";
    included = "Tout est inclus : %d pages";
    sizes_line = "%d pages dans chaque fichier";
    pages_per_file = "%d pages par fichier, en %s";
    links_checked = "%d liens internes, tous vérifiés";
    to_cut = "%d pages à découper";
  }

let es =
  {
    heading = "Descarga: %s";
    thanks = "Gracias por tu pedido. Descarga los archivos para tu tamaño de papel:";
    keep = "Guarda esta página: las nuevas versiones aparecen en la misma dirección.";
    print_note = "Imprimir al 100 % (tamaño real).";
    digital_note =
      "Para apps de notas como GoodNotes o Notability; ábrelo en modo lectura para usar los \
       enlaces.";
    page = "página";
    pages = "páginas";
    included = "Todo incluido: %d páginas";
    sizes_line = "%d páginas en cada archivo";
    pages_per_file = "%d páginas por archivo, en %s";
    links_checked = "%d enlaces internos, todos comprobados";
    to_cut = "%d páginas para recortar";
  }

let for_lang lang =
  match String.lowercase_ascii (List.hd (String.split_on_char '-' lang)) with
  | "de" -> de
  | "fr" -> fr
  | "es" -> es
  | _ -> en

(* The first placeholder in the text, %s or %d, takes the value: fill again for the next. *)
let fill template value =
  let at needle = Lfm_base.Text.find template needle in
  let first =
    match (at "%s", at "%d") with
    | Some a, Some b -> Some (min a b)
    | Some i, None | None, Some i -> Some i
    | None, None -> None
  in
  match first with
  | Some i ->
      String.sub template 0 i ^ value ^ String.sub template (i + 2) (String.length template - i - 2)
  | None -> template

let count w n = if n = 1 then "1 " ^ w.page else string_of_int n ^ " " ^ w.pages

let%test "texts in the buyer's language, English for others; counts and placeholders" =
  (for_lang "de-AT").page = "Seite" && (for_lang "nl").page = "page"
  && count (for_lang "de") 3 = "3 Seiten"
  && fill (for_lang "en").included "72" = "Everything included: 72 pages"
  && fill (for_lang "fr").heading "Plan" = "Téléchargement : Plan"
  && fill (fill (for_lang "en").pages_per_file "135") "A4, US Letter"
     = "135 pages per file, in A4, US Letter"

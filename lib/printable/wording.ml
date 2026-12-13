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
    heading = Lfm_deliver.Words.en.heading;
    thanks = "Thank you for your order. Download the files for your paper size:";
    keep = Lfm_deliver.Words.en.keep;
    print_note = "Print at 100% (actual size).";
    digital_note =
      "For note apps such as GoodNotes or Notability; open in read-only mode to use the links.";
    page = "page";
    pages = "pages";
    included = "Everything included: {} pages";
    sizes_line = "{} pages in every file";
    pages_per_file = "{} pages per file, in {}";
    links_checked = "{} internal links, every one checked";
    to_cut = "{} pages to cut out";
  }

let de =
  {
    heading = Lfm_deliver.Words.de.heading;
    thanks = "Danke für deine Bestellung. Lade die Dateien für dein Papierformat herunter:";
    keep = Lfm_deliver.Words.de.keep;
    print_note = "In Originalgröße (100 %) drucken.";
    digital_note =
      "Für Notiz-Apps wie GoodNotes oder Notability; im Lesemodus öffnen, damit die Links \
       funktionieren.";
    page = "Seite";
    pages = "Seiten";
    included = "Alles dabei: {} Seiten";
    sizes_line = "{} Seiten in jeder Datei";
    pages_per_file = "{} Seiten pro Datei, in {}";
    links_checked = "{} interne Links, jeder einzelne geprüft";
    to_cut = "{} Seiten zum Ausschneiden";
  }

let fr =
  {
    heading = Lfm_deliver.Words.fr.heading;
    thanks = "Merci pour votre commande. Téléchargez les fichiers de votre format de papier :";
    keep = Lfm_deliver.Words.fr.keep;
    print_note = "Imprimer à 100 % (taille réelle).";
    digital_note =
      "Pour les applications de notes comme GoodNotes ou Notability ; ouvrez en lecture seule pour \
       utiliser les liens.";
    page = "page";
    pages = "pages";
    included = "Tout est inclus : {} pages";
    sizes_line = "{} pages dans chaque fichier";
    pages_per_file = "{} pages par fichier, en {}";
    links_checked = "{} liens internes, tous vérifiés";
    to_cut = "{} pages à découper";
  }

let es =
  {
    heading = Lfm_deliver.Words.es.heading;
    thanks = "Gracias por tu pedido. Descarga los archivos para tu tamaño de papel:";
    keep = Lfm_deliver.Words.es.keep;
    print_note = "Imprimir al 100 % (tamaño real).";
    digital_note =
      "Para apps de notas como GoodNotes o Notability; ábrelo en modo lectura para usar los \
       enlaces.";
    page = "página";
    pages = "páginas";
    included = "Todo incluido: {} páginas";
    sizes_line = "{} páginas en cada archivo";
    pages_per_file = "{} páginas por archivo, en {}";
    links_checked = "{} enlaces internos, todos comprobados";
    to_cut = "{} páginas para recortar";
  }

let for_lang lang =
  match Lfm_base.Lang_tag.primary lang with "de" -> de | "fr" -> fr | "es" -> es | _ -> en

let fill = Lfm_deliver.Words.fill
let count w n = if n = 1 then "1 " ^ w.page else string_of_int n ^ " " ^ w.pages

let%test "texts in the buyer's language, English for others; counts and placeholders" =
  (for_lang "de-AT").page = "Seite" && (for_lang "nl").page = "page"
  && count (for_lang "de") 3 = "3 Seiten"
  && fill (for_lang "en").included "72" = "Everything included: 72 pages"
  && fill (for_lang "fr").heading "Plan" = "Téléchargement : Plan"
  && fill (fill (for_lang "en").pages_per_file "135") "A4, US Letter"
     = "135 pages per file, in A4, US Letter"

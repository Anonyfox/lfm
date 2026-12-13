type t = {
  heading : string;
  keep : string;
  version : string;
  licence_title : string;
  start_title : string;
  pdf_folder : string;
  fonts_folder : string;
  fonts_included : string;
  works_with : string;
  download : string;
  thanks : string;
  more : string;
  epub_note : string;
  pdf_note : string;
  chapters : string;
  kinds : (string * string) list;
}

let en =
  {
    heading = "Download: {}";
    keep = "Keep this page: updated versions appear here at the same address.";
    version = "Version";
    licence_title = "Licence";
    start_title = "Start here";
    pdf_folder = "PDF";
    fonts_folder = "Fonts";
    fonts_included = "Fonts included";
    works_with = "Works with";
    download = "Your download";
    thanks = "Thank you for your order. Download your files:";
    more = "More from {}";
    epub_note = "For e-readers and reading apps: Kindle, Apple Books, Kobo, tolino.";
    pdf_note = "To read on screen or print, with linked contents.";
    chapters = "chapters";
    kinds =
      [
        ("book", "Book");
        ("paper", "Paper");
        ("printable", "Printables");
        ("spreadsheet", "Spreadsheets");
        ("document", "Documents");
        ("deck", "Slides");
      ];
  }

let de =
  {
    heading = "Download: {}";
    keep = "Behalte diese Seite: Neue Versionen erscheinen unter derselben Adresse.";
    version = "Version";
    licence_title = "Lizenz";
    start_title = "Hier starten";
    pdf_folder = "PDF";
    fonts_folder = "Schriften";
    fonts_included = "Schriften inklusive";
    works_with = "Läuft mit";
    download = "Dein Download";
    thanks = "Danke für deine Bestellung. Hier lädst du deine Dateien herunter:";
    more = "Mehr von {}";
    epub_note = "Für E-Reader und Lese-Apps: Kindle, Apple Books, Kobo, tolino.";
    pdf_note = "Zum Lesen am Bildschirm oder Drucken, mit verlinktem Inhaltsverzeichnis.";
    chapters = "Kapitel";
    kinds =
      [
        ("book", "Buch");
        ("paper", "Paper");
        ("printable", "Druckvorlagen");
        ("spreadsheet", "Tabellen");
        ("document", "Dokumente");
        ("deck", "Folien");
      ];
  }

let fr =
  {
    heading = "Téléchargement : {}";
    keep = "Gardez cette page : les mises à jour paraissent à la même adresse.";
    version = "Version";
    licence_title = "Licence";
    start_title = "Pour commencer";
    pdf_folder = "PDF";
    fonts_folder = "Polices";
    fonts_included = "Polices incluses";
    works_with = "Compatible avec";
    download = "Votre téléchargement";
    thanks = "Merci pour votre commande. Téléchargez vos fichiers :";
    more = "Plus de {}";
    epub_note = "Pour liseuses et applis de lecture : Kindle, Apple Books, Kobo, tolino.";
    pdf_note = "À lire à l’écran ou à imprimer, avec une table des matières cliquable.";
    chapters = "chapitres";
    kinds =
      [
        ("book", "Livre");
        ("paper", "Article");
        ("printable", "Imprimables");
        ("spreadsheet", "Tableurs");
        ("document", "Documents");
        ("deck", "Diapositives");
      ];
  }

let es =
  {
    heading = "Descarga: {}";
    keep = "Guarda esta página: las nuevas versiones aparecen en la misma dirección.";
    version = "Versión";
    licence_title = "Licencia";
    start_title = "Empieza aquí";
    pdf_folder = "PDF";
    fonts_folder = "Fuentes";
    fonts_included = "Fuentes incluidas";
    works_with = "Funciona con";
    download = "Tu descarga";
    thanks = "Gracias por tu pedido. Descarga tus archivos:";
    more = "Más de {}";
    epub_note = "Para lectores electrónicos y apps de lectura: Kindle, Apple Books, Kobo, tolino.";
    pdf_note = "Para leer en pantalla o imprimir, con índice enlazado.";
    chapters = "capítulos";
    kinds =
      [
        ("book", "Libro");
        ("paper", "Artículo");
        ("printable", "Imprimibles");
        ("spreadsheet", "Hojas de cálculo");
        ("document", "Documentos");
        ("deck", "Diapositivas");
      ];
  }

let for_lang lang =
  match Lfm_base.Lang_tag.primary lang with "de" -> de | "fr" -> fr | "es" -> es | _ -> en

let fill template value =
  match Lfm_base.Text.find template "{}" with
  | Some i ->
      String.sub template 0 i ^ value ^ String.sub template (i + 2) (String.length template - i - 2)
  | None -> template

let%test "the first placeholder takes the value; other languages read English" =
  fill (fill "{} of {}" "2") "5" = "2 of 5"
  && (for_lang "de-AT").start_title = "Hier starten"
  && (for_lang "pt").keep = en.keep

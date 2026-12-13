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

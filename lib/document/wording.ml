type t = {
  guide_title : string;
  pdf_folder : string;
  fonts_folder : string;
  documents : string;
  open_ : string;
  word : string;
  docs : string;
  docs_copy : string;
  docs_link : string;
  pages : string;
  libreoffice : string;
  fill_title : string;
  fill : string;
  fill_done : string;
  restyle : string;
  rows : string;
  print : string;
  print_paper : string;
  licence_title : string;
  licence : string;
  version : string;
  fonts : string;
  included : string;
  included_one : string;
  works_with : string;
  editions : string;
  fonts_included : string;
  paper : string;
  zip : string;
  heading : string;
  thanks : string;
  thanks_links : string;
  link_note : string;
  keep : string;
  download : string;
}

let en =
  {
    guide_title = Lfm_deliver.Words.en.start_title;
    pdf_folder = Lfm_deliver.Words.en.pdf_folder;
    fonts_folder = Lfm_deliver.Words.en.fonts_folder;
    documents = "Your documents";
    open_ = "Open and edit";
    word =
      "Word (Windows and Mac): open the .docx file; the fonts are built in. Save under a new name \
       to keep the original for next time.";
    docs = "Google Docs: upload the .docx to Google Drive, then open it with Google Docs.";
    docs_copy = "Google Docs: open the link and click Make a copy; the copy is yours.";
    docs_link = "Make my Google Docs copy";
    pages =
      "Pages (Mac, iPad): install the fonts first: open each file in the Fonts folder and click \
       Install. Then open the .docx in Pages.";
    libreoffice = "LibreOffice: open the .docx file; the fonts are built in.";
    fill_title = "Fill in";
    fill = "Highlighted text is sample text for you to replace: click into it and type.";
    fill_done = "Done? Select everything (Ctrl+A or Cmd+A) and set the highlight color to None.";
    restyle =
      "The look lives in styles (Normal, Title, Heading 1 to 3): change a style once and every \
       heading or paragraph follows.";
    rows = "Tables grow: press Tab in the last cell to add a row.";
    print = "Print";
    print_paper = "Print at 100% (actual size) on {} paper; the file is set to it.";
    licence_title = Lfm_deliver.Words.en.licence_title;
    licence =
      "For your own and your organisation's use. Do not share or resell the files. The fonts are \
       under the SIL Open Font License; its text is in the Fonts folder.";
    version = Lfm_deliver.Words.en.version;
    fonts = "Fonts";
    included = "{} documents";
    included_one = "1 document";
    works_with = Lfm_deliver.Words.en.works_with;
    editions = "Editions: {}";
    fonts_included = Lfm_deliver.Words.en.fonts_included;
    paper = "{} paper";
    zip = "one ZIP per edition";
    heading = Lfm_deliver.Words.en.heading;
    thanks = "Thank you for your order. Download your files:";
    thanks_links = "Thank you for your order. Make your Google Docs copies or download your files:";
    link_note = "Opens Google Docs and makes a private copy in your own Google account.";
    keep = Lfm_deliver.Words.en.keep;
    download = Lfm_deliver.Words.en.download;
  }

let de =
  {
    guide_title = Lfm_deliver.Words.de.start_title;
    pdf_folder = Lfm_deliver.Words.de.pdf_folder;
    fonts_folder = Lfm_deliver.Words.de.fonts_folder;
    documents = "Deine Dokumente";
    open_ = "Öffnen und bearbeiten";
    word =
      "Word (Windows und Mac): Öffne die .docx-Datei; die Schriften sind eingebettet. Speichere \
       unter neuem Namen, dann bleibt das Original für das nächste Mal.";
    docs = "Google Docs: Lade die .docx in Google Drive hoch und öffne sie mit Google Docs.";
    docs_copy = "Google Docs: Öffne den Link und klicke auf Kopie erstellen; die Kopie gehört dir.";
    docs_link = "Meine Google-Docs-Kopie erstellen";
    pages =
      "Pages (Mac, iPad): Installiere zuerst die Schriften: Öffne jede Datei im Ordner Schriften \
       und klicke auf Installieren. Öffne dann die .docx in Pages.";
    libreoffice = "LibreOffice: Öffne die .docx-Datei; die Schriften sind eingebettet.";
    fill_title = "Ausfüllen";
    fill = "Markierter Text ist Beispieltext zum Ersetzen: hineinklicken und tippen.";
    fill_done =
      "Fertig? Alles markieren (Strg+A oder Cmd+A) und die Hervorhebungsfarbe auf Keine setzen.";
    restyle =
      "Das Aussehen steckt in Formatvorlagen (Standard, Titel, Überschrift 1 bis 3): Ändere eine \
       Vorlage einmal, und alle Überschriften oder Absätze folgen.";
    rows = "Tabellen wachsen: Drücke Tab in der letzten Zelle für eine neue Zeile.";
    print = "Drucken";
    print_paper = "Drucke in 100 % (Originalgröße) auf {}; die Datei ist darauf eingestellt.";
    licence_title = Lfm_deliver.Words.de.licence_title;
    licence =
      "Für deinen eigenen Gebrauch und den deiner Organisation. Gib die Dateien nicht weiter und \
       verkaufe sie nicht. Die Schriften stehen unter der SIL Open Font License; ihr Text liegt im \
       Ordner Schriften.";
    version = Lfm_deliver.Words.de.version;
    fonts = "Schriften";
    included = "{} Dokumente";
    included_one = "1 Dokument";
    works_with = Lfm_deliver.Words.de.works_with;
    editions = "Ausgaben: {}";
    fonts_included = Lfm_deliver.Words.de.fonts_included;
    paper = "{}-Papier";
    zip = "ein ZIP je Ausgabe";
    heading = Lfm_deliver.Words.de.heading;
    thanks = "Danke für deine Bestellung. Hier lädst du deine Dateien herunter:";
    thanks_links =
      "Danke für deine Bestellung. Erstelle deine Google-Docs-Kopien oder lade deine Dateien \
       herunter:";
    link_note = "Öffnet Google Docs und legt eine private Kopie in deinem Google-Konto an.";
    keep = Lfm_deliver.Words.de.keep;
    download = Lfm_deliver.Words.de.download;
  }

let fr =
  {
    guide_title = Lfm_deliver.Words.fr.start_title;
    pdf_folder = Lfm_deliver.Words.fr.pdf_folder;
    fonts_folder = Lfm_deliver.Words.fr.fonts_folder;
    documents = "Vos documents";
    open_ = "Ouvrir et modifier";
    word =
      "Word (Windows et Mac) : ouvrez le fichier .docx ; les polices y sont intégrées. \
       Enregistrez-le sous un autre nom pour garder l'original intact.";
    docs = "Google Docs : importez le .docx dans Google Drive, puis ouvrez-le avec Google Docs.";
    docs_copy = "Google Docs : ouvrez le lien et cliquez sur Créer une copie ; la copie est à vous.";
    docs_link = "Créer ma copie Google Docs";
    pages =
      "Pages (Mac, iPad) : installez d'abord les polices : ouvrez chaque fichier du dossier \
       Polices et cliquez sur Installer. Ouvrez ensuite le .docx dans Pages.";
    libreoffice = "LibreOffice : ouvrez le fichier .docx ; les polices y sont intégrées.";
    fill_title = "Remplir";
    fill = "Le texte surligné est un exemple à remplacer : cliquez dedans et tapez le vôtre.";
    fill_done =
      "Terminé ? Sélectionnez tout (Ctrl+A ou Cmd+A) et réglez la couleur de surlignage sur Aucune.";
    restyle =
      "L'apparence tient dans les styles (Normal, Titre, Titre 1 à 3) : modifiez un style une \
       fois, et tous les titres ou paragraphes suivent.";
    rows =
      "Les tableaux s'agrandissent : appuyez sur Tab dans la dernière cellule pour ajouter une \
       ligne.";
    print = "Imprimer";
    print_paper = "Imprimez à 100 % (taille réelle) sur papier {} ; le fichier est réglé dessus.";
    licence_title = Lfm_deliver.Words.fr.licence_title;
    licence =
      "Pour votre usage et celui de votre organisation. Ne partagez pas et ne revendez pas les \
       fichiers. Les polices sont sous SIL Open Font License ; son texte se trouve dans le dossier \
       Polices.";
    version = Lfm_deliver.Words.fr.version;
    fonts = "Polices";
    included = "{} documents";
    included_one = "1 document";
    works_with = Lfm_deliver.Words.fr.works_with;
    editions = "Éditions : {}";
    fonts_included = Lfm_deliver.Words.fr.fonts_included;
    paper = "papier {}";
    zip = "un ZIP par édition";
    heading = Lfm_deliver.Words.fr.heading;
    thanks = "Merci pour votre commande. Téléchargez vos fichiers :";
    thanks_links =
      "Merci pour votre commande. Créez vos copies Google Docs ou téléchargez vos fichiers :";
    link_note = "Ouvre Google Docs et crée une copie privée dans votre propre compte Google.";
    keep = Lfm_deliver.Words.fr.keep;
    download = Lfm_deliver.Words.fr.download;
  }

let es =
  {
    guide_title = Lfm_deliver.Words.es.start_title;
    pdf_folder = Lfm_deliver.Words.es.pdf_folder;
    fonts_folder = Lfm_deliver.Words.es.fonts_folder;
    documents = "Tus documentos";
    open_ = "Abrir y editar";
    word =
      "Word (Windows y Mac): abre el archivo .docx; las fuentes van incluidas. Guárdalo con otro \
       nombre y el original queda listo para la próxima vez.";
    docs = "Google Docs: sube el .docx a Google Drive y ábrelo con Google Docs.";
    docs_copy = "Google Docs: abre el enlace y haz clic en Hacer una copia; la copia es tuya.";
    docs_link = "Crear mi copia de Google Docs";
    pages =
      "Pages (Mac, iPad): instala primero las fuentes: abre cada archivo de la carpeta Fuentes y \
       haz clic en Instalar. Después abre el .docx en Pages.";
    libreoffice = "LibreOffice: abre el archivo .docx; las fuentes van incluidas.";
    fill_title = "Rellenar";
    fill = "El texto resaltado es un ejemplo para sustituir: haz clic en él y escribe.";
    fill_done =
      "¿Terminado? Selecciona todo (Ctrl+A o Cmd+A) y pon el color de resaltado en Sin color.";
    restyle =
      "El aspecto vive en los estilos (Normal, Título, Título 1 a 3): cambia un estilo una vez y \
       todos los títulos o párrafos lo siguen.";
    rows = "Las tablas crecen: pulsa Tab en la última celda para añadir una fila.";
    print = "Imprimir";
    print_paper = "Imprime al 100 % (tamaño real) en papel {}; el archivo ya está ajustado a él.";
    licence_title = Lfm_deliver.Words.es.licence_title;
    licence =
      "Para tu uso y el de tu organización. No compartas ni revendas los archivos. Las fuentes \
       están bajo la SIL Open Font License; su texto está en la carpeta Fuentes.";
    version = Lfm_deliver.Words.es.version;
    fonts = "Fuentes";
    included = "{} documentos";
    included_one = "1 documento";
    works_with = Lfm_deliver.Words.es.works_with;
    editions = "Ediciones: {}";
    fonts_included = Lfm_deliver.Words.es.fonts_included;
    paper = "papel {}";
    zip = "un ZIP por edición";
    heading = Lfm_deliver.Words.es.heading;
    thanks = "Gracias por tu pedido. Descarga tus archivos:";
    thanks_links = "Gracias por tu pedido. Crea tus copias de Google Docs o descarga tus archivos:";
    link_note = "Abre Google Docs y crea una copia privada en tu propia cuenta de Google.";
    keep = Lfm_deliver.Words.es.keep;
    download = Lfm_deliver.Words.es.download;
  }

let table = [ ("en", en); ("de", de); ("fr", fr); ("es", es) ]
let languages = List.map fst table
let for_lang lang = Option.value (List.assoc_opt (Lfm_base.Lang_tag.primary lang) table) ~default:en
let fill = Lfm_deliver.Words.fill
let count w n = if n = 1 then w.included_one else fill w.included (string_of_int n)

let prose w =
  [
    w.word;
    w.docs;
    w.docs_copy;
    w.pages;
    w.libreoffice;
    w.fill;
    w.fill_done;
    w.restyle;
    w.rows;
    fill w.print_paper "A4";
    w.licence;
    w.thanks;
    w.thanks_links;
    w.link_note;
    w.keep;
  ]

let%test "every language has its own wording, and any other falls back to English" =
  (for_lang "de-AT").guide_title = "Hier starten"
  && (for_lang "fr-CA").docs_link = "Créer ma copie Google Docs"
  && (for_lang "ES").guide_title = "Empieza aquí"
  && for_lang "nl" == en
  && fill en.included "3" = "3 documents"
  && fill de.paper "A4" = "A4-Papier"

let%test "every language fills every field" =
  List.for_all
    (fun (_, w) ->
      List.for_all
        (fun s -> String.trim s <> "")
        (prose w
        @ [
            w.guide_title;
            w.pdf_folder;
            w.fonts_folder;
            w.documents;
            w.open_;
            w.docs_link;
            w.fill_title;
            w.print;
            w.licence_title;
            w.version;
            w.fonts;
            w.works_with;
            w.fonts_included;
            w.included_one;
            w.zip;
            w.download;
          ])
      && List.for_all
           (fun s -> Lfm_base.Text.contains s "{}")
           [ w.print_paper; w.included; w.editions; w.paper; w.heading ])
    table

let%test "lfm's own wording passes the copy rules and deliver.meta in every language it has" =
  List.for_all
    (fun lang ->
      let w = for_lang lang in
      let at = Lfm_base.Diagnostic.file "wording.ml" in
      let found =
        Lfm_check.Text_check.check_blocks ~lang (List.map (fun t -> (t, at)) (prose w))
        @ Lfm_deliver.Meta.findings ~lang ~what:"The start guide"
            (List.map (fun t -> (at, t)) (prose w))
      in
      List.iter (fun (d : Lfm_base.Diagnostic.t) -> prerr_endline (lang ^ ": " ^ d.message)) found;
      found = [])
    languages

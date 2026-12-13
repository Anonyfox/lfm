type t = {
  start_title : string;
  copy_button : string;
  copy_example : string;
  sheets_note : string;
  no_link : string;
  need_title : string;
  need_sheets : string;
  need_excel : string;
  browser : string;
  computer : string;
  apps_title : string;
  excel : string;
  libreoffice : string;
  numbers : string;
  licence_title : string;
  licence : string;
  licence_files : string;
  version : string;
  thanks : string;
  thanks_files : string;
  keep : string;
  blank_note : string;
  example_note : string;
  start_note : string;
  start_note_files : string;
  excel_label : string;
  example_label : string;
  start_label : string;
  works_with : string;
  basic : string;
  tabs : string;
  formulas : string;
  editions : string;
}

let en =
  {
    start_title = "Start here";
    copy_button = "Make my Google Sheets copy";
    copy_example = "Open the filled example";
    sheets_note =
      "The button opens Google Sheets in your browser and makes a private copy in your own Google \
       account, so nobody else (not even the seller) sees what you type.";
    no_link =
      "Open the .xlsx file in Excel, or upload it to Google Drive and open it with Google Sheets \
       if you'd rather work in the browser.";
    need_title = "What you need";
    need_sheets = "For Google Sheets you need a free Google account, and that's all.";
    need_excel =
      "For Excel you need Excel 2016 or newer, Microsoft 365, or Excel for the web (the free one \
       in your browser works fine).";
    browser =
      "Download the files in a web browser, because shop apps such as the Etsy app can't open \
       downloads at all.";
    computer =
      "Set it up on a computer first; once that's done, the Google Sheets app on your phone is \
       handy for adding entries on the go.";
    apps_title = "Excel, LibreOffice and Numbers";
    excel = "Prefer Excel? Open the .xlsx file from your download and you're ready to go.";
    libreoffice =
      "LibreOffice Calc opens the same .xlsx file and computes every formula just as Excel does.";
    numbers =
      "Apple Numbers opens it too, but it drops the dropdowns and input checks, so type entries \
       exactly as they're listed there; on a Mac, Google Sheets or Excel keep everything working.";
    licence_title = "Licence";
    licence = "It's for your own use, so please don't share or resell the files or the copy link.";
    licence_files = "It's for your own use, so please don't share or resell the files.";
    version = "Version";
    thanks = "Thank you for your order! Make your copy or download the files here:";
    thanks_files = "Thank you for your order! Download the files here:";
    keep = "Keep this page, since updated versions appear here at the same address.";
    blank_note = "The blank template for Excel, Google Sheets, Numbers or LibreOffice.";
    example_note = "The same file filled with an example, so you can try it out first.";
    start_note = "The start guide with your Google Sheets copy link.";
    start_note_files = "The start guide: how to set it up in Excel or Google Sheets.";
    excel_label = "Excel";
    example_label = "example";
    start_label = "Start guide";
    works_with = "Works with";
    basic = "basic";
    tabs = "{} tabs";
    formulas = "{} formulas, each computed and checked";
    editions = "Editions: {}";
  }

let de =
  {
    start_title = "Hier starten";
    copy_button = "Meine Google-Sheets-Kopie erstellen";
    copy_example = "Ausgefülltes Beispiel öffnen";
    sheets_note =
      "Der Link öffnet Google Sheets im Browser und legt deine eigene private Kopie in deinem \
       Google-Konto an. Niemand sonst sieht, was du einträgst.";
    no_link =
      "Öffne die .xlsx-Datei in Excel, oder lade sie in Google Drive hoch und öffne sie mit Google \
       Sheets.";
    need_title = "Was du brauchst";
    need_sheets = "Für Google Sheets: ein kostenloses Google-Konto.";
    need_excel = "Für Excel: Excel 2016 oder neuer, Microsoft 365 oder Excel im Browser.";
    browser =
      "Lade die Dateien im Webbrowser herunter. Shop-Apps wie die Etsy-App öffnen keine Downloads.";
    computer =
      "Richte die Tabelle am Computer ein. Danach kannst du auf dem Handy mit der \
       Google-Sheets-App Einträge ergänzen.";
    apps_title = "Excel, LibreOffice und Numbers";
    excel = "Lieber Excel? Öffne die .xlsx-Datei aus deinem Download.";
    libreoffice = "LibreOffice Calc öffnet die .xlsx-Datei und berechnet jede Formel.";
    numbers =
      "Apple Numbers öffnet sie, verliert aber Auswahllisten und Eingabeprüfungen; trage Einträge \
       dort genau wie aufgeführt ein. Auf dem Mac behalten Google Sheets und Excel alles.";
    licence_title = "Lizenz";
    licence =
      "Für deinen eigenen Gebrauch. Bitte gib die Dateien und den Kopier-Link nicht weiter und \
       verkaufe sie nicht.";
    licence_files =
      "Für deinen eigenen Gebrauch. Bitte gib die Dateien nicht weiter und verkaufe sie nicht.";
    version = "Version";
    thanks = "Danke für deine Bestellung. Erstelle deine Kopie oder lade die Dateien herunter:";
    thanks_files = "Danke für deine Bestellung. Hier lädst du die Dateien herunter:";
    keep = "Behalte diese Seite: Neue Versionen erscheinen unter derselben Adresse.";
    blank_note = "Leere Vorlage für Excel, Google Sheets, Numbers oder LibreOffice.";
    example_note = "Mit Beispieldaten ausgefüllt, zum Ausprobieren.";
    start_note = "Startanleitung mit dem Kopier-Link für Google Sheets.";
    start_note_files = "Startanleitung: So richtest du sie in Excel oder Google Sheets ein.";
    excel_label = "Excel";
    example_label = "Beispiel";
    start_label = "Startanleitung";
    works_with = "Läuft mit";
    basic = "eingeschränkt";
    tabs = "{} Blätter";
    formulas = "{} Formeln, jede berechnet und geprüft";
    editions = "Ausgaben: {}";
  }

let fr =
  {
    start_title = "Pour commencer";
    copy_button = "Créer ma copie Google Sheets";
    copy_example = "Ouvrir l'exemple rempli";
    sheets_note =
      "Le lien ouvre Google Sheets dans votre navigateur et crée votre propre copie privée dans \
       votre compte Google. Personne d'autre ne voit ce que vous saisissez.";
    no_link =
      "Ouvrez le fichier .xlsx dans Excel, ou importez-le dans Google Drive et ouvrez-le avec \
       Google Sheets.";
    need_title = "Ce qu'il vous faut";
    need_sheets = "Pour Google Sheets : un compte Google gratuit.";
    need_excel = "Pour Excel : Excel 2016 ou plus récent, Microsoft 365 ou Excel pour le web.";
    browser =
      "Téléchargez les fichiers dans un navigateur web. Les applis des boutiques, comme l'appli \
       Etsy, n'ouvrent pas les téléchargements.";
    computer =
      "Faites la mise en place sur un ordinateur. Ensuite, l'appli Google Sheets du téléphone \
       suffit pour ajouter des entrées.";
    apps_title = "Excel, LibreOffice et Numbers";
    excel = "Vous préférez Excel ? Ouvrez le fichier .xlsx de votre téléchargement.";
    libreoffice = "LibreOffice Calc ouvre le fichier .xlsx et calcule chaque formule.";
    numbers =
      "Apple Numbers l'ouvre mais perd les listes déroulantes et les contrôles de saisie : tapez \
       les entrées exactement comme indiqué. Sur Mac, Google Sheets et Excel gardent tout.";
    licence_title = "Licence";
    licence =
      "Pour votre usage personnel. Merci de ne pas partager ni revendre les fichiers ou le lien de \
       copie.";
    licence_files = "Pour votre usage personnel. Merci de ne pas partager ni revendre les fichiers.";
    version = "Version";
    thanks = "Merci pour votre commande. Créez votre copie ou téléchargez les fichiers :";
    thanks_files = "Merci pour votre commande. Téléchargez les fichiers ici :";
    keep = "Gardez cette page : les mises à jour paraissent à la même adresse.";
    blank_note = "Modèle vierge pour Excel, Google Sheets, Numbers ou LibreOffice.";
    example_note = "Rempli d'un exemple, pour l'essayer.";
    start_note = "Guide de démarrage avec le lien de copie Google Sheets.";
    start_note_files = "Guide de démarrage : la mise en place dans Excel ou Google Sheets.";
    excel_label = "Excel";
    example_label = "exemple";
    start_label = "Guide de démarrage";
    works_with = "Compatible avec";
    basic = "limité";
    tabs = "{} onglets";
    formulas = "{} formules, chacune calculée et vérifiée";
    editions = "Éditions : {}";
  }

let es =
  {
    start_title = "Empieza aquí";
    copy_button = "Crear mi copia de Google Sheets";
    copy_example = "Abrir el ejemplo relleno";
    sheets_note =
      "El enlace abre Google Sheets en tu navegador y crea tu propia copia privada en tu cuenta de \
       Google. Nadie más ve lo que escribes.";
    no_link = "Abre el archivo .xlsx en Excel, o súbelo a Google Drive y ábrelo con Google Sheets.";
    need_title = "Lo que necesitas";
    need_sheets = "Para Google Sheets: una cuenta de Google gratuita.";
    need_excel = "Para Excel: Excel 2016 o posterior, Microsoft 365 o Excel para la web.";
    browser =
      "Descarga los archivos en un navegador web. Las apps de las tiendas, como la app de Etsy, no \
       abren descargas.";
    computer =
      "Configúrala en un ordenador. Después, la app de Google Sheets del móvil sirve para añadir \
       entradas.";
    apps_title = "Excel, LibreOffice y Numbers";
    excel = "¿Prefieres Excel? Abre el archivo .xlsx de tu descarga.";
    libreoffice = "LibreOffice Calc abre el archivo .xlsx y calcula cada fórmula.";
    numbers =
      "Apple Numbers lo abre, pero pierde las listas desplegables y las comprobaciones de entrada: \
       escribe las entradas tal como aparecen. En Mac, Google Sheets y Excel lo conservan todo.";
    licence_title = "Licencia";
    licence =
      "Para tu uso personal. Por favor, no compartas ni revendas los archivos ni el enlace de \
       copia.";
    licence_files = "Para tu uso personal. Por favor, no compartas ni revendas los archivos.";
    version = "Versión";
    thanks = "Gracias por tu pedido. Crea tu copia o descarga los archivos:";
    thanks_files = "Gracias por tu pedido. Descarga los archivos aquí:";
    keep = "Guarda esta página: las nuevas versiones aparecen en la misma dirección.";
    blank_note = "Plantilla vacía para Excel, Google Sheets, Numbers o LibreOffice.";
    example_note = "Con datos de ejemplo, para probarla.";
    start_note = "Guía de inicio con el enlace de copia de Google Sheets.";
    start_note_files = "Guía de inicio: cómo prepararla en Excel o Google Sheets.";
    excel_label = "Excel";
    example_label = "ejemplo";
    start_label = "Guía de inicio";
    works_with = "Funciona con";
    basic = "básico";
    tabs = "{} pestañas";
    formulas = "{} fórmulas, cada una calculada y comprobada";
    editions = "Ediciones: {}";
  }

let table = [ ("en", en); ("de", de); ("fr", fr); ("es", es) ]
let languages = List.map fst table

let for_lang lang =
  let base =
    String.lowercase_ascii
      (match String.index_opt lang '-' with Some i -> String.sub lang 0 i | None -> lang)
  in
  Option.value (List.assoc_opt base table) ~default:en

let fill template x = Lfm_base.Text.replace_all template ~sub:"{}" ~by:x

let%test "every language has its own wording, and any other falls back to English" =
  (for_lang "de-AT").start_title = "Hier starten"
  && (for_lang "fr-CA").copy_button = "Créer ma copie Google Sheets"
  && for_lang "nl" == en
  && fill en.tabs "6" = "6 tabs"

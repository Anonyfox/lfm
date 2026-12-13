type t = {
  guide_title : string;
  pdf_folder : string;
  fonts_folder : string;
  decks : string;
  open_ : string;
  powerpoint : string;
  slides : string;
  slides_copy : string;
  slides_link : string;
  keynote : string;
  libreoffice : string;
  present_title : string;
  present : string;
  prints : string;
  fill_title : string;
  fill : string;
  fill_done : string;
  restyle : string;
  new_slide : string;
  licence_title : string;
  licence : string;
  version : string;
  included : string;
  included_one : string;
  slide_count : string;
  slide_one : string;
  minutes : string;
  minute_one : string;
  notes : string;
  quiz : string;
  questions : string;
  question_one : string;
  answer_key : string;
  notes_file : string;
  quiz_file : string;
  attendance : string;
  attendance_file : string;
  attendance_guide : string;
  works_with : string;
  languages : string;
  fonts_included : string;
  zip : string;
  heading : string;
  thanks : string;
  thanks_links : string;
  link_note : string;
  keep : string;
  download : string;
}

(* English and German are Go lfm's (deliver.go), word for word; the download page's lines and the
   singulars are lfm's own, as the document's. *)
let en =
  {
    guide_title = Lfm_deliver.Words.en.start_title;
    pdf_folder = Lfm_deliver.Words.en.pdf_folder;
    fonts_folder = Lfm_deliver.Words.en.fonts_folder;
    decks = "Your decks";
    open_ = "Open";
    powerpoint =
      "PowerPoint (Windows and Mac): open the .pptx file; the fonts are built in. Save under a new \
       name to keep the original for next time.";
    slides =
      "Google Slides: upload the .pptx to Google Drive, then open it with Google Slides. The fonts \
       are Google Fonts, so Slides shows them too.";
    slides_copy = "Google Slides: open the link and click Make a copy; the copy is yours.";
    slides_link = "Make my Google Slides copy";
    keynote =
      "Keynote (Mac, iPad): install the fonts first: open each file in the Fonts folder and click \
       Install. Then open the .pptx in Keynote.";
    libreoffice = "LibreOffice Impress: open the .pptx file; the fonts are built in.";
    present_title = "Present";
    present =
      "Presenter view (PowerPoint: Slide Show > Use Presenter View; Keynote: Play > Presenter \
       Display) shows the speaker notes on your screen only.";
    prints =
      "The PDF folder holds the slides, the speaker notes beside every slide to print and read \
       from, and, where the deck asks questions, the quiz sheet to hand out with its answer key on \
       the last page.";
    fill_title = "Make it yours";
    fill =
      "Highlighted text is sample text for you to replace: your company, dates, places. Click into \
       it and type.";
    fill_done = "Done? Select the text and set the highlight color to No Color.";
    restyle =
      "The look lives in the slide master (View > Slide Master): change a layout once and every \
       slide on it follows.";
    new_slide = "New slide: Home > New Slide offers the deck's own layouts, so it matches the rest.";
    licence_title = Lfm_deliver.Words.en.licence_title;
    licence =
      "For presenting within your own organisation. Do not share or resell the files. The fonts \
       are under the SIL Open Font License; its text is in the Fonts folder.";
    version = Lfm_deliver.Words.en.version;
    included = "{} decks";
    included_one = "1 deck";
    slide_count = "{} slides";
    slide_one = "1 slide";
    minutes = "{} minutes";
    minute_one = "1 minute";
    notes = "speaker notes";
    quiz = "quiz";
    questions = "{} quiz questions";
    question_one = "1 quiz question";
    answer_key = "Answer key";
    notes_file = "Notes";
    quiz_file = "Quiz";
    attendance = "attendance sheet";
    attendance_file = "Attendance";
    attendance_guide =
      "The attendance sheet in the PDF folder records who was trained, when, by whom and on what: \
       print it for every session and have each participant sign it.";
    works_with = Lfm_deliver.Words.en.works_with;
    languages = "Languages: {}";
    fonts_included = Lfm_deliver.Words.en.fonts_included;
    zip = "one ZIP per language";
    heading = Lfm_deliver.Words.en.heading;
    thanks = "Thank you for your order. Download your files:";
    thanks_links =
      "Thank you for your order. Make your Google Slides copies or download your files:";
    link_note = "Opens Google Slides and makes a private copy in your own Google account.";
    keep = Lfm_deliver.Words.en.keep;
    download = Lfm_deliver.Words.en.download;
  }

let de =
  {
    guide_title = Lfm_deliver.Words.de.start_title;
    pdf_folder = Lfm_deliver.Words.de.pdf_folder;
    fonts_folder = Lfm_deliver.Words.de.fonts_folder;
    decks = "Deine Präsentationen";
    open_ = "Öffnen";
    powerpoint =
      "PowerPoint (Windows und Mac): Öffne die .pptx-Datei; die Schriften sind eingebettet. \
       Speichere unter neuem Namen, dann bleibt das Original für das nächste Mal.";
    slides =
      "Google Präsentationen: Lade die .pptx in Google Drive hoch und öffne sie mit Google \
       Präsentationen. Die Schriften sind Google Fonts, sie werden also auch dort angezeigt.";
    slides_copy =
      "Google Präsentationen: Öffne den Link und klicke auf Kopie erstellen; die Kopie gehört dir.";
    slides_link = "Meine Google-Präsentationen-Kopie erstellen";
    keynote =
      "Keynote (Mac, iPad): Installiere zuerst die Schriften: Öffne jede Datei im Ordner Schriften \
       und klicke auf Installieren. Öffne dann die .pptx in Keynote.";
    libreoffice = "LibreOffice Impress: Öffne die .pptx-Datei; die Schriften sind eingebettet.";
    present_title = "Präsentieren";
    present =
      "Die Referentenansicht (PowerPoint: Bildschirmpräsentation > Referentenansicht verwenden; \
       Keynote: Wiedergabe > Moderatormonitor) zeigt die Sprechernotizen nur auf deinem \
       Bildschirm.";
    prints =
      "Im Ordner PDF liegen die Folien, die Sprechernotizen neben jeder Folie zum Ausdrucken und \
       Ablesen und, wo die Präsentation Fragen stellt, der Quizbogen zum Austeilen mit der Lösung \
       auf der letzten Seite.";
    fill_title = "Anpassen";
    fill =
      "Markierter Text ist Beispieltext zum Ersetzen: dein Betrieb, Termine, Orte. Hineinklicken \
       und tippen.";
    fill_done = "Fertig? Text markieren und die Hervorhebungsfarbe auf Keine Farbe setzen.";
    restyle =
      "Das Aussehen steckt im Folienmaster (Ansicht > Folienmaster): Ändere ein Layout einmal, und \
       alle Folien darauf folgen.";
    new_slide =
      "Neue Folie: Start > Neue Folie bietet die Layouts der Präsentation, so passt sie zum Rest.";
    licence_title = Lfm_deliver.Words.de.licence_title;
    licence =
      "Zum Präsentieren in deiner eigenen Organisation. Gib die Dateien nicht weiter und verkaufe \
       sie nicht. Die Schriften stehen unter der SIL Open Font License; ihr Text liegt im Ordner \
       Schriften.";
    version = Lfm_deliver.Words.de.version;
    included = "{} Präsentationen";
    included_one = "1 Präsentation";
    slide_count = "{} Folien";
    slide_one = "1 Folie";
    minutes = "{} Minuten";
    minute_one = "1 Minute";
    notes = "Sprechernotizen";
    quiz = "Quiz";
    questions = "{} Quizfragen";
    question_one = "1 Quizfrage";
    answer_key = "Lösung";
    notes_file = "Sprechernotizen";
    quiz_file = "Quiz";
    attendance = "Unterweisungsnachweis";
    attendance_file = "Unterweisungsnachweis";
    attendance_guide =
      "Der Unterweisungsnachweis im Ordner PDF hält fest, wer wann von wem worin unterwiesen \
       wurde: Druck ihn zu jeder Unterweisung aus und lass alle Teilnehmenden unterschreiben.";
    works_with = Lfm_deliver.Words.de.works_with;
    languages = "Sprachen: {}";
    fonts_included = Lfm_deliver.Words.de.fonts_included;
    zip = "ein ZIP je Sprache";
    heading = Lfm_deliver.Words.de.heading;
    thanks = "Danke für deine Bestellung. Hier lädst du deine Dateien herunter:";
    thanks_links =
      "Danke für deine Bestellung. Erstelle deine Google-Präsentationen-Kopien oder lade deine \
       Dateien herunter:";
    link_note =
      "Öffnet Google Präsentationen und legt eine private Kopie in deinem Google-Konto an.";
    keep = Lfm_deliver.Words.de.keep;
    download = Lfm_deliver.Words.de.download;
  }

let fr =
  {
    guide_title = Lfm_deliver.Words.fr.start_title;
    pdf_folder = Lfm_deliver.Words.fr.pdf_folder;
    fonts_folder = Lfm_deliver.Words.fr.fonts_folder;
    decks = "Vos présentations";
    open_ = "Ouvrir";
    powerpoint =
      "PowerPoint (Windows et Mac) : ouvrez le fichier .pptx ; les polices y sont intégrées. \
       Enregistrez-le sous un autre nom pour garder l'original intact.";
    slides =
      "Google Slides : importez le .pptx dans Google Drive, puis ouvrez-le avec Google Slides. Les \
       polices sont des Google Fonts, Slides les affiche donc aussi.";
    slides_copy =
      "Google Slides : ouvrez le lien et cliquez sur Créer une copie ; la copie est à vous.";
    slides_link = "Créer ma copie Google Slides";
    keynote =
      "Keynote (Mac, iPad) : installez d'abord les polices : ouvrez chaque fichier du dossier \
       Polices et cliquez sur Installer. Ouvrez ensuite le .pptx dans Keynote.";
    libreoffice = "LibreOffice Impress : ouvrez le fichier .pptx ; les polices y sont intégrées.";
    present_title = "Présenter";
    present =
      "Le mode Présentateur (PowerPoint : Diaporama > Utiliser le mode Présentateur ; Keynote : \
       Lecture > Moniteur de l'intervenant) affiche les notes de l'orateur sur votre écran \
       seulement.";
    prints =
      "Le dossier PDF contient les diapositives, les notes de l'orateur à côté de chaque \
       diapositive, à imprimer pour les lire, et, quand la présentation pose des questions, le \
       quiz à distribuer avec son corrigé en dernière page.";
    fill_title = "Personnaliser";
    fill =
      "Le texte surligné est un exemple à remplacer : votre entreprise, vos dates, vos lieux. \
       Cliquez dedans et tapez le vôtre.";
    fill_done =
      "Terminé ? Sélectionnez le texte et réglez la couleur de surlignage sur Aucune couleur.";
    restyle =
      "L'apparence tient dans le masque des diapositives (Affichage > Masque des diapositives) : \
       modifiez une disposition une fois, et toutes les diapositives qui l'utilisent suivent.";
    new_slide =
      "Nouvelle diapositive : Accueil > Nouvelle diapositive propose les dispositions de la \
       présentation, elle s'accorde donc avec le reste.";
    licence_title = Lfm_deliver.Words.fr.licence_title;
    licence =
      "Pour présenter au sein de votre propre organisation. Ne partagez pas et ne revendez pas les \
       fichiers. Les polices sont sous SIL Open Font License ; son texte se trouve dans le dossier \
       Polices.";
    version = Lfm_deliver.Words.fr.version;
    included = "{} présentations";
    included_one = "1 présentation";
    slide_count = "{} diapositives";
    slide_one = "1 diapositive";
    minutes = "{} minutes";
    minute_one = "1 minute";
    notes = "notes de l'orateur";
    quiz = "quiz";
    questions = "{} questions de quiz";
    question_one = "1 question de quiz";
    answer_key = "Corrigé";
    notes_file = "Notes";
    quiz_file = "Quiz";
    attendance = "feuille d'émargement";
    attendance_file = "Feuille d'émargement";
    attendance_guide =
      "La feuille d'émargement du dossier PDF consigne qui a été formé, quand, par qui et sur quoi \
       : imprimez-la à chaque session et faites-la signer par chaque participant.";
    works_with = Lfm_deliver.Words.fr.works_with;
    languages = "Langues : {}";
    fonts_included = Lfm_deliver.Words.fr.fonts_included;
    zip = "un ZIP par langue";
    heading = Lfm_deliver.Words.fr.heading;
    thanks = "Merci pour votre commande. Téléchargez vos fichiers :";
    thanks_links =
      "Merci pour votre commande. Créez vos copies Google Slides ou téléchargez vos fichiers :";
    link_note = "Ouvre Google Slides et crée une copie privée dans votre propre compte Google.";
    keep = Lfm_deliver.Words.fr.keep;
    download = Lfm_deliver.Words.fr.download;
  }

let es =
  {
    guide_title = Lfm_deliver.Words.es.start_title;
    pdf_folder = Lfm_deliver.Words.es.pdf_folder;
    fonts_folder = Lfm_deliver.Words.es.fonts_folder;
    decks = "Tus presentaciones";
    open_ = "Abrir";
    powerpoint =
      "PowerPoint (Windows y Mac): abre el archivo .pptx; las fuentes van incluidas. Guárdalo con \
       otro nombre y el original queda listo para la próxima vez.";
    slides =
      "Presentaciones de Google: sube el .pptx a Google Drive y ábrelo con Presentaciones de \
       Google. Las fuentes son Google Fonts, así que también se ven allí.";
    slides_copy =
      "Presentaciones de Google: abre el enlace y haz clic en Hacer una copia; la copia es tuya.";
    slides_link = "Crear mi copia de Presentaciones de Google";
    keynote =
      "Keynote (Mac, iPad): instala primero las fuentes: abre cada archivo de la carpeta Fuentes y \
       haz clic en Instalar. Después abre el .pptx en Keynote.";
    libreoffice = "LibreOffice Impress: abre el archivo .pptx; las fuentes van incluidas.";
    present_title = "Presentar";
    present =
      "La vista del moderador (PowerPoint: Presentación con diapositivas > Usar vista del \
       moderador; Keynote: Reproducir > Pantalla del presentador) muestra las notas del orador \
       solo en tu pantalla.";
    prints =
      "La carpeta PDF trae las diapositivas, las notas del orador junto a cada diapositiva para \
       imprimirlas y leerlas y, donde la presentación hace preguntas, el cuestionario para \
       repartir con las soluciones en la última página.";
    fill_title = "Hazla tuya";
    fill =
      "El texto resaltado es un ejemplo para sustituir: tu empresa, fechas, lugares. Haz clic en \
       él y escribe.";
    fill_done = "¿Terminado? Selecciona el texto y pon el color de resaltado en Sin color.";
    restyle =
      "El aspecto vive en el patrón de diapositivas (Vista > Patrón de diapositivas): cambia un \
       diseño una vez y todas las diapositivas que lo usan lo siguen.";
    new_slide =
      "Nueva diapositiva: Inicio > Nueva diapositiva ofrece los diseños de la presentación, así \
       encaja con el resto.";
    licence_title = Lfm_deliver.Words.es.licence_title;
    licence =
      "Para presentar dentro de tu propia organización. No compartas ni revendas los archivos. Las \
       fuentes están bajo la SIL Open Font License; su texto está en la carpeta Fuentes.";
    version = Lfm_deliver.Words.es.version;
    included = "{} presentaciones";
    included_one = "1 presentación";
    slide_count = "{} diapositivas";
    slide_one = "1 diapositiva";
    minutes = "{} minutos";
    minute_one = "1 minuto";
    notes = "notas del orador";
    quiz = "cuestionario";
    questions = "{} preguntas de cuestionario";
    question_one = "1 pregunta de cuestionario";
    answer_key = "Soluciones";
    notes_file = "Notas";
    quiz_file = "Cuestionario";
    attendance = "registro de asistencia";
    attendance_file = "Registro de asistencia";
    attendance_guide =
      "El registro de asistencia de la carpeta PDF deja constancia de quién recibió la formación, \
       cuándo, de quién y sobre qué: imprímelo en cada sesión y haz que cada participante lo \
       firme.";
    works_with = Lfm_deliver.Words.es.works_with;
    languages = "Idiomas: {}";
    fonts_included = Lfm_deliver.Words.es.fonts_included;
    zip = "un ZIP por idioma";
    heading = Lfm_deliver.Words.es.heading;
    thanks = "Gracias por tu pedido. Descarga tus archivos:";
    thanks_links =
      "Gracias por tu pedido. Crea tus copias de Presentaciones de Google o descarga tus archivos:";
    link_note =
      "Abre Presentaciones de Google y crea una copia privada en tu propia cuenta de Google.";
    keep = Lfm_deliver.Words.es.keep;
    download = Lfm_deliver.Words.es.download;
  }

let table = [ ("en", en); ("de", de); ("fr", fr); ("es", es) ]
let languages = List.map fst table
let for_lang lang = Option.value (List.assoc_opt (Lfm_base.Lang_tag.primary lang) table) ~default:en
let fill = Lfm_deliver.Words.fill
let plural ~one ~many n = if n = 1 then one else fill many (string_of_int n)
let count w n = plural ~one:w.included_one ~many:w.included n

let facts ?(attendance = false) w ~slides ~minutes ~notes ~questions =
  String.concat ", "
    (List.concat
       [
         [ plural ~one:w.slide_one ~many:w.slide_count slides ];
         (if minutes > 0 then [ plural ~one:w.minute_one ~many:w.minutes minutes ] else []);
         (if notes then [ w.notes ] else []);
         (if questions > 0 then [ plural ~one:w.question_one ~many:w.questions questions ] else []);
         (if attendance then [ w.attendance ] else []);
       ])

let prose w =
  [
    w.powerpoint;
    w.slides;
    w.slides_copy;
    w.keynote;
    w.libreoffice;
    w.present;
    w.prints;
    w.attendance_guide;
    w.fill;
    w.fill_done;
    w.restyle;
    w.new_slide;
    w.licence;
    w.thanks;
    w.thanks_links;
    w.link_note;
    w.keep;
  ]

let%test "every language has its own wording, and any other falls back to English" =
  (for_lang "de-AT").guide_title = "Hier starten"
  && (for_lang "fr-CA").slides_link = "Créer ma copie Google Slides"
  && (for_lang "ES").guide_title = "Empieza aquí"
  && for_lang "nl" == en
  && count en 1 = "1 deck"
  && count de 2 = "2 Präsentationen"

let%test "a deck's facts name what it has, Go's order" =
  facts en ~slides:11 ~minutes:15 ~notes:true ~questions:2
  = "11 slides, 15 minutes, speaker notes, 2 quiz questions"
  && facts de ~slides:1 ~minutes:0 ~notes:false ~questions:1 = "1 Folie, 1 Quizfrage"
  && facts de ~slides:9 ~minutes:0 ~notes:false ~questions:0 ~attendance:true
     = "9 Folien, Unterweisungsnachweis"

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
            w.decks;
            w.open_;
            w.slides_link;
            w.present_title;
            w.fill_title;
            w.licence_title;
            w.version;
            w.included_one;
            w.slide_one;
            w.minute_one;
            w.notes;
            w.quiz;
            w.question_one;
            w.answer_key;
            w.notes_file;
            w.quiz_file;
            w.attendance;
            w.attendance_file;
            w.works_with;
            w.fonts_included;
            w.zip;
            w.download;
          ])
      && List.for_all
           (fun s -> Lfm_base.Text.contains s "{}")
           [ w.included; w.slide_count; w.minutes; w.questions; w.languages; w.heading ])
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

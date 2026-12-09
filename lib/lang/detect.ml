(* Which of copy.machine's 8 languages a text is written in (section 13): by its function words,
   the short words every sentence of a language uses and its neighbours mostly do not. A word
   several languages share counts for each of them by the share it has; a text whose best language
   does not stand out clearly is no language of the eight. *)

let function_words =
  [
    ("en", [ "the"; "and"; "is"; "of"; "to"; "that"; "with"; "for"; "this"; "you"; "are"; "not"; "it"; "was"; "have"; "which" ]);
    ("de", [ "der"; "die"; "das"; "und"; "ist"; "nicht"; "mit"; "für"; "ein"; "eine"; "auf"; "sich"; "dem"; "den"; "auch"; "ich"; "wir"; "sie" ]);
    ("fr", [ "le"; "les"; "et"; "est"; "des"; "une"; "pour"; "dans"; "pas"; "qui"; "sur"; "avec"; "vous"; "nous"; "être"; "au"; "du"; "ce" ]);
    ("es", [ "el"; "los"; "las"; "y"; "es"; "que"; "por"; "para"; "una"; "con"; "del"; "pero"; "como"; "está"; "más"; "lo"; "se" ]);
    ("it", [ "il"; "gli"; "che"; "è"; "di"; "per"; "una"; "con"; "non"; "sono"; "della"; "anche"; "come"; "più"; "questo"; "si"; "nel" ]);
    ("pt", [ "os"; "uma"; "não"; "é"; "em"; "para"; "com"; "do"; "da"; "que"; "mais"; "como"; "são"; "está"; "também"; "se"; "no" ]);
    ("nl", [ "het"; "een"; "en"; "is"; "van"; "dat"; "niet"; "met"; "voor"; "op"; "zijn"; "ook"; "je"; "maar"; "wat"; "wij"; "deze" ]);
    ("pl", [ "się"; "nie"; "jest"; "że"; "na"; "do"; "jak"; "ale"; "co"; "od"; "tak"; "to"; "czy"; "są"; "już"; "dla"; "przez" ]);
  ]
[@@ocamlformat "disable"]

(* Each word's weight in each language: 1 shared by how many languages hold it. *)
let weights =
  let t = Hashtbl.create 160 in
  List.iter
    (fun (lang, ws) ->
      List.iter
        (fun w -> Hashtbl.replace t w (lang :: Option.value ~default:[] (Hashtbl.find_opt t w)))
        ws)
    function_words;
  t

let languages = List.map fst function_words

let language text =
  let score = Hashtbl.create 8 in
  List.iter
    (fun w ->
      match Hashtbl.find_opt weights w with
      | Some langs ->
          let share = 1. /. Float.of_int (List.length langs) in
          List.iter
            (fun l ->
              Hashtbl.replace score l (share +. Option.value ~default:0. (Hashtbl.find_opt score l)))
            langs
      | None -> ())
    (Machine.words (Lfm_base.Utf8.lowercase text));
  match
    List.sort
      (fun (_, a) (_, b) -> compare b a)
      (Hashtbl.fold (fun l s acc -> (l, s) :: acc) score [])
  with
  | (best, a) :: rest ->
      let second = match rest with (_, b) :: _ -> b | [] -> 0. in
      if a >= 3. && a >= 1.25 *. second then Some best else None
  | [] -> None

(* ── Tests ── *)

let%test "each of the eight told apart by a sentence or two" =
  List.for_all
    (fun (want, text) -> language text = Some want)
    [
      ("en", "The team is ready to help you with the move, and it was easy for us to plan this.");
      ("de", "Die Feier ist nicht weit, und wir haben auch einen Tisch für dich auf der Terrasse.");
      ( "fr",
        "Le restaurant est ouvert pour les groupes, et nous avons une salle avec vue sur le port."
      );
      ("es", "El equipo está listo para la mudanza y los precios son más bajos que en el centro.");
      ( "it",
        "Il ristorante è aperto per gli eventi, e non ci sono costi nascosti per una cena di \
         gruppo." );
      ("pt", "O restaurante está aberto para os grupos, e não há custos com uma reserva também.");
      ( "nl",
        "Het restaurant is open voor groepen, en je kunt ook een tafel op het terras reserveren." );
      ("pl", "Restauracja jest otwarta dla grup, a stolik na tarasie można zarezerwować już dziś.");
    ]

let%test "too little to tell, or numbers and names, is no language" =
  language "Hi" = None && language "2026 · GastroRocket · Hamburg" = None && language "" = None

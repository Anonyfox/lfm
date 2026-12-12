open Lfm_base
module S = Lfm_lang.Split

(* What a book never prints (rewrite/book.md §5.2): AI, unless AI is its subject; how it was made;
   hedges and liability boilerplate; that its people are invented; text left from drafting. Each
   leaked into the trial books on its own, so each is an error wherever a reader or a buyer meets
   the text. *)

type kind = Ai | Made | Hedge | Invented | Draft
type hit = { line : int; kind : kind; sentence : string }

type tag =
  | T_ai  (** names AI *)
  | T_hedge  (** a hedge on its own *)
  | T_self  (** the book naming itself: "this book" *)
  | T_self_hedge  (** a hedge once the book names itself: "this book does not replace" *)
  | T_invented  (** says something is invented *)
  | T_people  (** what a fiction notice calls invented: characters, names, events *)
  | T_verb  (** past participles of making: written, generated *)
  | T_draft  (** text left from drafting *)

(* Lowercase phrases, word by word; a word ending in * matches every word it starts, and needs three
   letters before the *. All eight book languages at once: a phrase of one language does not turn
   up in another's prose. *)
let phrases =
  [
    ( T_ai,
      [
        "artificial intelligence";
        "artificially intelligent";
        "language model*";
        "machine learning";
        "neural network*";
        "chatbot*";
        "chatgpt";
        "openai";
        "llm";
        "llms";
        "gpt";
        "midjourney";
        "dall e";
        "stable diffusion";
        "künstlich* intelligenz";
        "sprachmodell*";
        "maschinell* lern*";
        "neuronal* netz*";
        "intelligence* artificielle*";
        "modèle* de langage";
        "modèle* de langue";
        "apprentissage automatique";
        "réseau* de neurones";
        "réseaux neuronaux";
        "inteligencia* artificial*";
        "modelo* de lenguaje";
        "aprendizaje automático";
        "red* neuronal*";
        "intelligenz* artificial*";
        "modell* linguistic*";
        "apprendimento automatico";
        "ret* neural*";
        "kunstmatige intelligentie";
        "taalmodel*";
        "neura* netwerk*";
        "inteligência* artificia*";
        "modelo* de linguagem";
        "aprendizado de máquina";
        "aprendizagem automática";
        "rede* neura*";
        "sztuczn* inteligencj*";
        "model* językow*";
        "uczeni* maszynow*";
        "sie* neuronow*";
      ] );
    ( T_hedge,
      [
        "not legal advice";
        "not financial advice";
        "not medical advice";
        "not tax advice";
        "not investment advice";
        "not professional advice";
        "does not constitute legal";
        "does not constitute financial";
        "does not constitute medical";
        "does not constitute professional";
        "not a substitute for";
        "no substitute for professional";
        "for informational purposes";
        "for information purposes";
        "for educational purposes";
        "for general information";
        "general information only";
        "is general education";
        "is general information";
        "consult a qualified";
        "consult a licensed";
        "consult a professional";
        "consult with a qualified";
        "consult with a professional";
        "consult your doctor";
        "consult your physician";
        "consult your own";
        "seek professional advice";
        "seek professional help";
        "seek the advice of";
        "speak with a qualified";
        "talk to a qualified";
        "at your own risk";
        "assume* no responsibility";
        "assume* no liability";
        "accept* no liability";
        "accept* no responsibility";
        "disclaim any liability";
        "disclaims any liability";
        "disclaim all liability";
        "disclaim any responsibility";
        "disclaim all responsibility";
        "results may vary";
        "individual results";
        "i am not a lawyer";
        "i'm not a lawyer";
        "i am not a doctor";
        "i'm not a doctor";
        "any resemblance to actual";
        "any resemblance to real";
        "any resemblance to persons";
        "not exhaustive";
        "not an exhaustive";
        "no claim to completeness";
        "do your own research";
        "the author is not responsible";
        "keine rechtsberatung";
        "keine steuerberatung";
        "keine anlageberatung";
        "keine finanzberatung";
        "keine medizinische beratung";
        "keine ärztliche beratung";
        "kein ersatz für";
        "ersetzt keine";
        "ersetzt nicht die";
        "ersetzt nicht den";
        "dient der information";
        "dient nur der";
        "dient lediglich der";
        "zu informationszwecken";
        "allgemeinen information*";
        "angaben ohne gewähr";
        "alle angaben ohne";
        "übernimmt keine gewähr";
        "übernehmen keine gewähr";
        "übernimmt keine haftung";
        "übernehmen keine haftung";
        "erfolgt auf eigene gefahr";
        "geschieht auf eigene gefahr";
        "nutzung auf eigene gefahr";
        "anwendung auf eigene gefahr";
        "erfolgt auf eigenes risiko";
        "nutzung auf eigenes risiko";
        "ärztlichen rat";
        "professionellen rat";
        "fachkundigen rat";
        "konsultieren sie einen";
        "konsultiere einen";
        "jede ähnlichkeit mit lebenden";
        "jede ähnlichkeit mit realen";
        "jede ähnlichkeit mit tatsächlichen";
        "jede ähnlichkeit mit wirklichen";
        "ähnlichkeiten mit lebenden";
        "erhebt keinen anspruch";
        "keinen anspruch auf vollständigkeit";
        "ich bin kein anwalt";
        "ich bin kein arzt";
        "ich bin keine ärztin";
        "ich bin keine anwältin";
        "ne constitue pas un conseil";
        "ne constitue en aucun cas";
        "pas un conseil juridique";
        "pas un conseil financier";
        "pas un avis médical";
        "ne remplace pas l'avis";
        "ne remplace pas un avis";
        "ne remplace pas une consultation";
        "ne remplace en aucun cas";
        "à titre informatif";
        "à des fins d'information";
        "à des fins informatives";
        "à des fins éducatives";
        "consultez un professionnel";
        "consulter un professionnel";
        "consultez votre médecin";
        "demandez conseil à un";
        "à vos risques et périls";
        "à vos propres risques";
        "décline toute responsabilité";
        "toute ressemblance avec des";
        "sans prétendre à l'exhaustivité";
        "n'est pas exhaustive";
        "n'est pas exhaustif";
        "no constituye asesoramiento";
        "no constituye un consejo";
        "no es asesoramiento";
        "no sustituye el consejo";
        "no sustituye la consulta";
        "no reemplaza el consejo";
        "con fines informativos";
        "con fines educativos";
        "a título informativo";
        "consulte a un profesional";
        "consulta a un profesional";
        "consulte con un profesional";
        "consulta con un profesional";
        "consulte a su médico";
        "bajo su propio riesgo";
        "bajo tu propio riesgo";
        "no se hace responsable";
        "no se responsabiliza";
        "cualquier parecido con la realidad";
        "cualquier parecido con personas";
        "cualquier semejanza con la realidad";
        "cualquier semejanza con personas";
        "no pretende ser exhaustiv*";
        "no es exhaustiv*";
        "non costituisce consulenza";
        "non costituisce un consiglio";
        "non sostituisce il parere";
        "non sostituisce la consulenza";
        "a scopo informativo";
        "a scopo puramente";
        "a fini informativi";
        "a scopo educativo";
        "consultare un professionista";
        "consulta un professionista";
        "rivolgersi a un professionista";
        "consulta il tuo medico";
        "consultare il proprio medico";
        "a proprio rischio";
        "a tuo rischio";
        "declina ogni responsabilità";
        "ogni riferimento a fatti";
        "ogni riferimento a persone";
        "ogni somiglianza con persone";
        "ogni somiglianza con fatti";
        "non è esaustiv*";
        "pretesa di completezza";
        "pretesa di esaustività";
        "geen juridisch advies";
        "geen financieel advies";
        "geen medisch advies";
        "geen professioneel advies";
        "vervangt geen professioneel";
        "vervangt geen advies";
        "vervangt niet het advies";
        "uitsluitend ter informatie";
        "louter informatief";
        "ter algemene informatie";
        "raadpleeg een professional";
        "raadpleeg een deskundige";
        "raadpleeg een arts";
        "raadpleeg je arts";
        "op eigen risico";
        "aanvaardt geen aansprakelijkheid";
        "aanvaarden geen aansprakelijkheid";
        "elke gelijkenis met bestaande";
        "iedere gelijkenis met bestaande";
        "geen aanspraak op volledigheid";
        "niet uitputtend";
        "não constitui aconselhamento";
        "não constitui consultoria";
        "não substitui a consulta";
        "não substitui o aconselhamento";
        "não substitui o parecer";
        "para fins informativos";
        "fins educativos";
        "fins meramente informativos";
        "consulte um profissional";
        "procure um profissional";
        "consulte seu médico";
        "consulte o seu médico";
        "por sua conta e risco";
        "não se responsabiliza";
        "qualquer semelhança com pessoas";
        "qualquer semelhança com a realidade";
        "qualquer semelhança com fatos";
        "não é exaustiv*";
        "nie stanowi porady";
        "nie stanowi doradztwa";
        "nie zastępuje porady";
        "nie zastępuje konsultacji";
        "w celach informacyjnych";
        "w celach edukacyjnych";
        "skonsultuj się z";
        "skonsultuj się ze";
        "na własne ryzyko";
        "nie ponosi odpowiedzialności";
        "nie ponoszą odpowiedzialności";
        "wszelkie podobieństwo do";
        "nie wyczerpuje tematu";
      ] );
    ( T_self,
      [
        "this book";
        "this guide";
        "this novel";
        "this novella";
        "this story";
        "these stories";
        "this text";
        "these pages";
        "this edition";
        "this work";
        "this handbook";
        "this workbook";
        "dies* buch*";
        "dies* roman*";
        "dies* novelle*";
        "dies* ratgeber*";
        "dies* geschichte*";
        "dies* text*";
        "dies* seiten";
        "dies* werk*";
        "dies* handbuch*";
        "ce livre";
        "ce roman";
        "ce guide";
        "ce texte";
        "cet ouvrage";
        "ces pages";
        "ce récit";
        "ce manuel";
        "est* libro*";
        "est* novela*";
        "est* guía*";
        "est* texto*";
        "est* páginas";
        "est* obra*";
        "est* manual*";
        "quest* libr*";
        "quest* romanz*";
        "quest* guid*";
        "quest* test*";
        "quest* pagin*";
        "quest'opera";
        "quest* manual*";
        "dit boek";
        "deze roman";
        "deze gids";
        "deze tekst";
        "deze pagina's";
        "dit werk";
        "dit handboek";
        "est* livro*";
        "est* romance*";
        "est* guia*";
        "ta książka";
        "tej książce";
        "tej książki";
        "tę książkę";
        "tą książką";
        "niniejsz* książk*";
        "ta powieść";
        "tej powieści";
        "ten poradnik";
        "tym poradniku";
        "tego poradnika";
        "ten tekst";
        "tego tekstu";
        "te strony";
      ] );
    ( T_self_hedge,
      [
        "not intended";
        "not meant to";
        "cannot replace";
        "can't replace";
        "does not replace";
        "doesn't replace";
        "is no substitute";
        "is not a substitute";
        "not a replacement";
        "makes no claim*";
        "is not exhaustive";
        "kein ersatz";
        "ersetzt nicht";
        "ersetzt keine";
        "nicht gedacht";
        "nicht als ersatz";
        "erhebt keinen";
        "ne remplace";
        "ne saurait";
        "n'a pas vocation";
        "ne prétend pas";
        "no sustituye";
        "no reemplaza";
        "no pretende";
        "non sostituisce";
        "non intende";
        "non pretende";
        "non vuole sostituire";
        "vervangt geen";
        "vervangt niet";
        "is niet bedoeld";
        "não substitui";
        "não pretende";
        "não tem a pretensão";
        "nie zastępuje";
        "nie zastąpi";
        "nie ma na celu";
        "nie pretenduje";
      ] );
    ( T_invented,
      [
        "are fictional";
        "is fictional";
        "are fictitious";
        "is fictitious";
        "are invented";
        "are made up";
        "purely coincidental";
        "product* of the author's imagination";
        "used fictitiously";
        "frei erfunden";
        "sind erfunden";
        "ist erfunden";
        "sind fiktiv";
        "ist fiktiv";
        "rein zufällig";
        "sont fictifs";
        "sont fictives";
        "sont imaginaires";
        "purement fortuite";
        "pure coïncidence";
        "fruit de l'imagination";
        "son ficticios";
        "son ficticias";
        "producto de la imaginación";
        "fruto de la imaginación";
        "pura coincidencia";
        "mera coincidencia";
        "sono immaginari";
        "sono frutto della fantasia";
        "frutto della fantasia";
        "puramente casuale";
        "sono fittizi";
        "zijn fictief";
        "zijn verzonnen";
        "berust op toeval";
        "louter toeval";
        "zuiver toeval";
        "são fictícios";
        "são fictícias";
        "fruto da imaginação";
        "mera coincidência";
        "pura coincidência";
        "są fikcyjne";
        "są fikcyjni";
        "czysto przypadkowe";
        "jest przypadkowe";
        "wytworem wyobraźni";
      ] );
    ( T_people,
      [
        "characters";
        "names";
        "events";
        "persons";
        "people";
        "places";
        "incidents";
        "figuren";
        "personen";
        "namen";
        "handlung";
        "ereignisse";
        "orte";
        "personnages";
        "noms";
        "événements";
        "personnes";
        "lieux";
        "personajes";
        "nombres";
        "hechos";
        "personas";
        "lugares";
        "acontecimientos";
        "personaggi";
        "nomi";
        "eventi";
        "persone";
        "luoghi";
        "fatti";
        "personages";
        "gebeurtenissen";
        "plaatsen";
        "personagens";
        "nomes";
        "eventos";
        "pessoas";
        "postacie";
        "imiona";
        "wydarzenia";
        "osoby";
        "miejsca";
      ] );
    ( T_verb,
      [
        "generated";
        "written";
        "wrote";
        "created";
        "produced";
        "drafted";
        "composed";
        "generiert";
        "geschrieben";
        "erstellt";
        "verfasst";
        "erzeugt";
        "entstanden";
        "écrit*";
        "généré*";
        "rédigé*";
        "créé*";
        "escrit*";
        "generad*";
        "redactad*";
        "cread*";
        "scritt*";
        "generat*";
        "redatt*";
        "creat*";
        "geschreven";
        "gegenereerd";
        "gemaakt";
        "opgesteld";
        "gerad*";
        "redigid*";
        "criad*";
        "napisan*";
        "wygenerowan*";
        "stworzon*";
        "utworzon*";
      ] );
    ( T_draft,
      [
        "i hope this helps";
        "hope this helps";
        "here is the chapter";
        "here's the chapter";
        "here is chapter";
        "here's chapter";
        "here is the revised";
        "here's the revised";
        "word count";
        "lorem ipsum";
        "ich hoffe das hilft";
        "hier ist das kapitel";
        "hier ist kapitel";
        "wortanzahl";
        "wortzahl";
        "voici le chapitre";
        "aquí está el capítulo";
        "aquí tienes el capítulo";
        "ecco il capitolo";
        "hier is het hoofdstuk";
        "ik hoop dat dit helpt";
        "aqui está o capítulo";
        "espero que isso ajude";
        "oto rozdział";
      ] );
  ]

(* Words that only count as tools once the book names itself and how it was made. *)
let tool_stems =
  [
    "tool";
    "software";
    "digital";
    "automat";
    "algorith";
    "werkzeug";
    "outil";
    "logiciel";
    "numérique";
    "herramienta";
    "algoritm";
    "strument";
    "hulpmiddel";
    "digita";
    "ferrament";
    "narzędzi";
    "oprogramow";
    "cyfrow";
  ]

(* A nonfiction book is about the real world: a word for fiction in it is about the book. *)
let fictional_stems =
  [
    "fictional";
    "fictitious";
    "fiktiv";
    "fictif";
    "fictive";
    "fictici";
    "fittizi";
    "fictief";
    "fictíci";
    "fikcyjn";
  ]

(* Acronyms name AI only in capitals: "ai" is Italian for "to the", "si" Spanish for "if". *)
let acronyms lang =
  let base =
    String.lowercase_ascii (if String.length lang >= 2 then String.sub lang 0 2 else lang)
  in
  [ "AI"; "A.I."; "LLM"; "LLMs" ]
  @
  match base with
  | "de" -> [ "KI"; "K.I." ]
  | "fr" | "es" | "it" | "pt" -> [ "IA"; "I.A." ]
  | "pl" -> [ "SI" ]
  | _ -> []

(* Strings in hand-made drafts that no reader should meet. *)
let draft_marks = [ "[insert"; "[todo"; "[tbd"; "[placeholder"; "{{" ]

(* ── Matching ── *)

type pat = { words : (string * bool) array; tag : tag }
(** Each word, and whether it matches as a prefix. *)

let bit = function
  | T_ai -> 1
  | T_hedge -> 2
  | T_self -> 4
  | T_self_hedge -> 8
  | T_invented -> 16
  | T_people -> 32
  | T_verb -> 64
  | T_draft -> 128

let stem w = if String.ends_with ~suffix:"*" w then String.sub w 0 (String.length w - 1) else w

(* A word's first three bytes and its length class, as one int: the table's key. A prefix pattern
   keeps three letters before its *, so its key is a whole word's too. *)
let key_of s off len =
  let k = min len 3 in
  let v = ref k in
  for j = 0 to k - 1 do
    v := !v lor (Char.code s.[off + j] lsl (8 * (j + 1)))
  done;
  !v

let sub_eq s off w =
  let len = String.length w in
  let rec go j = j >= len || (s.[off + j] = w.[j] && go (j + 1)) in
  go 0

(* The phrases by their first word's key, in an open table of lists: one multiply and one array
   read per word of the book, the common case being an empty bucket. *)
let buckets = 4096
let slot k = ((k * 0x9E3779B1) lsr 16) land (buckets - 1)

let table =
  lazy
    (let t = Array.make buckets [] in
     List.iter
       (fun (tag, ps) ->
         List.iter
           (fun p ->
             let words =
               String.split_on_char ' ' p
               |> List.filter (( <> ) "")
               |> List.map (fun w -> (stem w, String.ends_with ~suffix:"*" w))
               |> Array.of_list
             in
             let w0, _ = words.(0) in
             let k = key_of w0 0 (String.length w0) in
             t.(slot k) <- (k, { words; tag }) :: t.(slot k))
           ps)
       phrases;
     t)

let fold s =
  let n = String.length s in
  let b = Bytes.create n in
  let o = ref 0 and i = ref 0 in
  let put c =
    Bytes.unsafe_set b !o c;
    incr o
  in
  while !i < n do
    let c = s.[!i] in
    if c >= 'A' && c <= 'Z' then (
      put (Char.unsafe_chr (Char.code c + 32));
      incr i)
    else if Char.code c < 0x80 then (
      put c;
      incr i)
    else if c = '\xe2' && !i + 2 < n && s.[!i + 1] = '\x80' && s.[!i + 2] = '\x99' then (
      put '\'';
      i := !i + 3)
    else if (c = '\xc3' || c = '\xc4' || c = '\xc5') && !i + 1 < n then (
      let cp = ((Char.code c land 0x1f) lsl 6) lor (Char.code s.[!i + 1] land 0x3f) in
      let cp =
        if cp >= 0xc0 && cp <= 0xde && cp <> 0xd7 then cp + 0x20
        else if ((cp >= 0x100 && cp <= 0x137) || (cp >= 0x14a && cp <= 0x177)) && cp land 1 = 0 then
          cp + 1
        else if ((cp >= 0x139 && cp <= 0x148) || (cp >= 0x179 && cp <= 0x17e)) && cp land 1 = 1 then
          cp + 1
        else cp
      in
      put (Char.unsafe_chr (0xc0 lor (cp lsr 6)));
      put (Char.unsafe_chr (0x80 lor (cp land 0x3f)));
      i := !i + 2)
    else (
      put c;
      incr i)
  done;
  Bytes.sub_string b 0 !o

(* Words as start offset, end offset and line, three ints each, and their count. Separators:
   ASCII that is not a letter, digit or apostrophe, and the UTF-8 punctuation books use (dashes,
   curly quotes, ellipsis, guillemets, no-break space). An apostrophe at either end of a word is a
   quote mark. *)
let tokens low =
  let n = String.length low in
  let a = Array.make ((n / 2 * 3) + 6) 0 in
  let k = ref 0 and start = ref (-1) and line = ref 1 in
  let close e =
    if !start >= 0 then begin
      let s = ref !start and e = ref e in
      while !s < !e && String.unsafe_get low !s = '\'' do
        incr s
      done;
      while !e > !s && String.unsafe_get low (!e - 1) = '\'' do
        decr e
      done;
      if !e > !s then (
        a.(!k) <- !s;
        a.(!k + 1) <- !e;
        a.(!k + 2) <- !line;
        k := !k + 3);
      start := -1
    end
  in
  let i = ref 0 in
  while !i < n do
    let c = String.unsafe_get low !i in
    let width =
      match c with
      | 'a' .. 'z' | '0' .. '9' | '\'' -> 0
      | '\n' -> 1
      | '\xe2' -> 3
      | '\xc2' when !i + 1 < n -> (
          match low.[!i + 1] with
          | '\xa0' | '\xab' | '\xbb' | '\xb7' | '\xbf' | '\xa1' -> 2
          | _ -> 0)
      | c when Char.code c >= 0x80 -> 0
      | _ -> 1
    in
    if width > 0 then (
      close !i;
      if c = '\n' then incr line;
      i := !i + width)
    else (
      if !start < 0 then start := !i;
      incr i)
  done;
  close n;
  (a, !k / 3)

(* Calls [f i tag] for each phrase that starts at word [i]; [skip tag] passes over phrases whose
   tag is already known. *)
let each_match ?(skip = fun _ -> false) low (a, cnt) f =
  let t = Lazy.force table in
  for i = 0 to cnt - 1 do
    let s = a.(3 * i) and e = a.((3 * i) + 1) in
    let k = key_of low s (e - s) in
    match t.(slot k) with
    | [] -> ()
    | ps ->
        List.iter
          (fun (pk, p) ->
            let n = Array.length p.words in
            if pk = k && i + n <= cnt && not (skip p.tag) then begin
              let ok = ref true and j = ref 0 in
              while !ok && !j < n do
                let w, prefix = p.words.(!j) in
                let s = a.(3 * (i + !j)) and e = a.((3 * (i + !j)) + 1) in
                let len = String.length w in
                ok := (if prefix then e - s >= len else e - s = len) && sub_eq low s w;
                incr j
              done;
              if !ok then f i p.tag
            end)
          ps
  done

let tags_of low toks =
  let found = ref 0 in
  each_match ~skip:(fun t -> !found land bit t <> 0) low toks (fun _ t -> found := !found lor bit t);
  !found

(* Calls [f i] for each word that starts with one of [stems]. *)
let each_stem low (a, cnt) stems f =
  for i = 0 to cnt - 1 do
    let s = a.(3 * i) and e = a.((3 * i) + 1) in
    if List.exists (fun st -> e - s >= String.length st && sub_eq low s st) stems then f i
  done

let has_stem low toks stems =
  let found = ref false in
  each_stem low toks stems (fun _ -> found := true);
  !found

let analyse text =
  let low = fold text in
  let toks = tokens low in
  (low, toks, tags_of low toks)

let letter c = match c with 'a' .. 'z' | 'A' .. 'Z' -> true | c -> Char.code c >= 0x80
let alnum c = letter c || match c with '0' .. '9' -> true | _ -> false
let boundary s i = i < 0 || i >= String.length s || not (alnum s.[i])

(* Calls [f line] for each acronym of the language in [s]. *)
let each_acronym lang s f =
  let acs = acronyms lang and n = String.length s in
  let line = ref 1 in
  for i = 0 to n - 1 do
    match String.unsafe_get s i with
    | '\n' -> incr line
    | 'A' | 'K' | 'I' | 'S' | 'L' ->
        if
          boundary s (i - 1)
          && List.exists
               (fun ac ->
                 let l = String.length ac in
                 i + l <= n && sub_eq s i ac && boundary s (i + l))
               acs
        then f !line
    | _ -> ()
  done

let has_acronym lang s =
  let found = ref false in
  each_acronym lang s (fun _ -> found := true);
  !found

let has_draft low =
  (String.contains low '[' || String.contains low '{')
  && List.exists (Text.contains low) draft_marks

(* The lines where something might leak, from one pass over the whole source: what [judge] reads
   closely. Markdown is not stripped here, so this finds a superset; the close reading decides. *)
let candidates ~lang ~fiction source =
  let low = fold source in
  let ((a, _) as toks) = tokens low in
  let lines = Hashtbl.create 8 in
  let mark l = Hashtbl.replace lines l () in
  let triggers = bit T_ai lor bit T_hedge lor bit T_self lor bit T_invented lor bit T_draft in
  each_match low toks (fun i t -> if bit t land triggers <> 0 then mark a.((3 * i) + 2));
  if not fiction then each_stem low toks fictional_stems (fun i -> mark a.((3 * i) + 2));
  each_acronym lang source mark;
  if has_draft low then
    List.iteri
      (fun i l -> if has_draft (fold l) then mark (i + 1))
      (String.split_on_char '\n' source);
  lines

(* ── Markdown to the text a reader sees ── *)

(* One line of Markdown or HTML as read: link targets, URLs, footnote marks, tags and emphasis
   gone, link and image text kept. *)
let visible line =
  let n = String.length line in
  let b = Buffer.create n in
  let skip_to i c = match String.index_from_opt line i c with Some j -> j + 1 | None -> n in
  let rec go i =
    if i >= n then ()
    else if i + 1 < n && line.[i] = ']' && line.[i + 1] = '(' then go (skip_to i ')')
    else if i + 1 < n && line.[i] = '[' && line.[i + 1] = '^' then
      let j = skip_to i ']' in
      go (if j < n && line.[j] = ':' then j + 1 else j)
    else if
      line.[i] = 'h'
      && ((i + 7 <= n && sub_eq line i "http://") || (i + 8 <= n && sub_eq line i "https://"))
    then (
      let j = ref i in
      while !j < n && line.[!j] <> ' ' do
        incr j
      done;
      go !j)
    else if
      line.[i] = '<'
      && i + 1 < n
      && (letter line.[i + 1] || line.[i + 1] = '/' || line.[i + 1] = '!')
    then (
      Buffer.add_char b ' ';
      go (skip_to i '>'))
    else (
      (match line.[i] with
      | '*' | '_' | '`' | '#' | '|' | '~' -> Buffer.add_char b ' '
      | '!' when i + 1 < n && line.[i + 1] = '[' -> ()
      | '>' when String.trim (String.sub line 0 i) = "" -> Buffer.add_char b ' '
      | c -> Buffer.add_char b c);
      go (i + 1))
  in
  go 0;
  Buffer.contents b

let cut s = if Utf8.length s > 140 then Utf8.sub s 0 137 ^ "\xe2\x80\xa6" else s

(* One sentence's verdict, most specific first. *)
let judge ~lang ~fiction ~ai_ok ~hedges ~narration sentence =
  let low, toks, tags = analyse sentence in
  let has t = tags land bit t <> 0 in
  (* Disclaimers are the book speaking: in fiction only its narration, never a character. *)
  let ntags =
    if narration == sentence then tags
    else
      let _, _, t = analyse narration in
      t
  in
  let nhas t = ntags land bit t <> 0 in
  let ai = has T_ai || has_acronym lang sentence in
  let made = has T_self && has T_verb in
  if ai && made then Some Made
  else if ai && not ai_ok then Some Ai
  else if made && List.exists (Text.contains low) tool_stems then Some Made
  else if hedges && (nhas T_hedge || (nhas T_self && nhas T_self_hedge)) then Some Hedge
  else if hedges && nhas T_invented && ((not fiction) || nhas T_people) then Some Invented
  else if hedges && (not fiction) && has_stem low toks fictional_stems then Some Invented
  else if has T_draft || has_draft low then Some Draft
  else None

(* Paragraphs of visible text with the line each of their lines starts at; fenced code and HTML
   comments are not read. *)
let paragraphs source =
  let lines = String.split_on_char '\n' source in
  let out = ref [] and cur = ref [] and fence = ref false and comment = ref false in
  let flush () =
    if !cur <> [] then out := List.rev !cur :: !out;
    cur := []
  in
  List.iteri
    (fun i l ->
      let t = String.trim l in
      if String.starts_with ~prefix:"```" t || String.starts_with ~prefix:"~~~" t then (
        flush ();
        fence := not !fence)
      else if !fence then ()
      else if !comment then (if Text.contains t "-->" then comment := false)
      else if String.starts_with ~prefix:"<!--" t then (
        flush ();
        if not (Text.contains t "-->") then comment := true)
      else if t = "" then flush ()
      else cur := (i + 1, visible l) :: !cur)
    lines;
  flush ();
  List.rev !out

(* The text with every quoted span blanked byte for byte: what the narrator says, not the cast.
   Each quote mark opens or closes, whatever its shape; a paragraph that opens a quote and never
   closes it is speech to its end. *)
let narration text =
  let b = Bytes.of_string text and n = String.length text in
  let inside = ref false in
  let i = ref 0 in
  while !i < n do
    let w =
      match text.[!i] with
      | '"' -> 1
      | '\xe2'
        when !i + 2 < n
             && text.[!i + 1] = '\x80'
             && List.mem text.[!i + 2] [ '\x9c'; '\x9d'; '\x9e'; '\xb9'; '\xba' ] ->
          3
      | '\xc2' when !i + 1 < n && (text.[!i + 1] = '\xab' || text.[!i + 1] = '\xbb') -> 2
      | _ -> 0
    in
    if w > 0 then (
      inside := not !inside;
      Bytes.fill b !i w ' ';
      i := !i + w)
    else (
      if !inside then Bytes.set b !i ' ';
      incr i)
  done;
  Bytes.to_string b

let scan ~lang ~fiction ~ai ~hedges source =
  let lines = candidates ~lang ~fiction source in
  if Hashtbl.length lines = 0 then []
  else
    List.concat_map
      (fun para ->
        if not (List.exists (fun (l, _) -> Hashtbl.mem lines l) para) then []
        else
          let text = String.concat " " (List.map snd para) in
          (* The line a byte of the joined text came from. *)
          let starts =
            let pos = ref 0 in
            List.map
              (fun (line, s) ->
                let p = !pos in
                pos := !pos + String.length s + 1;
                (p, line))
              para
          in
          let line_at off =
            List.fold_left
              (fun acc (p, l) -> if p <= off then l else acc)
              (snd (List.hd starts))
              starts
          in
          let narr = if fiction then narration text else text in
          List.filter_map
            (fun (a, b) ->
              let s = String.sub text a (b - a) in
              let narration = if fiction then String.sub narr a (b - a) else s in
              Option.map
                (fun kind -> { line = line_at a; kind; sentence = cut (String.trim s) })
                (judge ~lang ~fiction ~ai_ok:ai ~hedges ~narration s))
            (S.sentences ~lang text))
      (paragraphs source)

let names_ai ~lang text =
  let _, _, tags = analyse text in
  tags land bit T_ai <> 0 || has_acronym lang text

let about_ai ~lang (plan : Plan.t) =
  names_ai ~lang
    (String.concat "\n"
       (Option.value (List.assoc_opt "Promise" plan.sections) ~default:""
        :: List.map (fun (n, r) -> n ^ " " ^ r) plan.cast
       @ List.map (fun (f, v, _) -> f ^ " " ^ v) plan.canon))

(* ── Findings ── *)

let message = function
  | Ai -> "names AI"
  | Made -> "says how the book was made"
  | Hedge -> "hedges"
  | Invented -> "says its people are invented"
  | Draft -> "carries text left from drafting"

let fix = function
  | Ai ->
      "Delete it. The book names AI only when AI is its subject in the concept's Promise, Cast or \
       Canon; how the book was made goes in listing.md's AI section, for the stores."
  | Made -> "Delete it. How the book was made goes in listing.md's AI section, for the stores only."
  | Hedge | Invented ->
      "Delete it and state what holds. A disclaimer the subject truly needs goes in Notice: in the \
       concept's Book section, printed on the copyright page at the back."
  | Draft -> "Delete it: it was left from writing the book."

let findings ~file ~what hits =
  List.filteri (fun i _ -> i < 3) hits
  |> List.map (fun h ->
      Rule.at Book_rules.meta file ~line:h.line
        (Printf.sprintf "%s %s: %s" what (message h.kind) (Text.quote h.sentence))
        ~fix:(fix h.kind))

(* ── Tests ── *)

let%fixture kinds ?(lang = "en") ?(fiction = false) ?(ai = false) ?(hedges = true) s =
  List.map (fun h -> h.kind) (scan ~lang ~fiction ~ai ~hedges s)

let%test "AI is named only when it is the subject; how the book was made never" =
  kinds ~lang:"de" ~fiction:true "Sie fragte die KI nach dem Wetter, und die KI log." = [ Ai ]
  && kinds ~lang:"de" ~fiction:true ~ai:true "Sie fragte die KI nach dem Wetter." = []
  && kinds ~lang:"de" ~fiction:true ~ai:true
       "Der gesamte literarische Text dieser Novelle wurde mit künstlicher Intelligenz generiert."
     = [ Made ]
  && kinds ~ai:true "AI generated the text of this guide." = [ Made ]
  && kinds "This guide was written with digital tools." = [ Made ]
  && kinds "Use ChatGPT to draft the letter." = [ Ai ]
  && kinds ~lang:"it" ~fiction:true "Andò ai giardini con gli amici." = []
  && kinds ~lang:"fr" "Ce livre a été rédigé avec l'aide de l'IA." = [ Made ]
  && kinds ~lang:"pl" "Ten tekst powstał przy użyciu sztucznej inteligencji." = [ Ai ]
  && kinds ~lang:"de" ~fiction:true "Er hatte den Brief selbst geschrieben." = []

let%test "hedges, invented people and drafting text, in any of the book languages" =
  kinds "This is general education for US renters, not legal advice." = [ Hedge ]
  && kinds "This book cannot replace a lawyer who knows your city." = [ Hedge ]
  && kinds ~lang:"de" "Dieser Ratgeber ersetzt keine Rechtsberatung." = [ Hedge ]
  && kinds ~lang:"es" "Consulte a un profesional antes de firmar." = [ Hedge ]
  && kinds ~lang:"nl" "Gebruik op eigen risico." = [ Hedge ]
  && kinds "Jo and Mel are fictional." = [ Invented ]
  && kinds "Here's the full fictional statement Jo received." = [ Invented ]
  && kinds ~lang:"de" ~fiction:true "Personen, Orte und Ereignisse sind frei erfunden."
     = [ Invented ]
  && kinds ~lang:"de" ~fiction:true ~hedges:false "Personen und Orte sind frei erfunden." = []
  && kinds ~fiction:true "\"It was pure coincidence,\" she said." = []
  && kinds ~fiction:true "\"I'm not a doctor. Use it at your own risk,\" he said." = []
  && kinds ~fiction:true "Use it at your own risk." = [ Hedge ]
  && kinds ~lang:"de" ~fiction:true "\u{bb}Die KI hat recht\u{ab}, sagte sie." = [ Ai ]
  && kinds ~lang:"de" ~fiction:true "Es gab keine Gew\u{e4}hr gegen das Ungl\u{fc}ck." = []
  && kinds "I hope this helps with your move." = [ Draft ]
  && kinds "Call [insert number] before noon." = [ Draft ]
  && kinds "Ask the landlord for the deposit in writing, and keep the receipt." = []

let%test "Markdown is read as a reader sees it: emphasis, links, quotes, captions and notes" =
  let md =
    "# Eins\n\n\
     This is *not* legal\n\
     advice.\n\n\
     > Written by AI.\n\n\
     ![A chart made with Midjourney](../images/c.png)\n\n\
     ```\n\
     AI in code\n\
     ```\n\n\
     <!-- AI note -->\n\n\
     [^1]: See [the law](https://ai.example.com/AI).\n"
  in
  List.map (fun h -> (h.line, h.kind)) (scan ~lang:"en" ~fiction:false ~ai:false ~hedges:true md)
  = [ (3, Hedge); (6, Ai); (8, Ai) ]

let%test "every * pattern keeps three letters before the *" =
  List.for_all
    (fun (_, ps) ->
      List.for_all
        (fun p ->
          List.for_all
            (fun w -> (not (String.ends_with ~suffix:"*" w)) || String.length (stem w) >= 3)
            (String.split_on_char ' ' p))
        ps)
    phrases

let%prop
    "never raises on Markdown-like input in any language, and every line is in the text [budget \
     300ms: 500 generated texts]" =
  let pieces =
    [
      "AI";
      "KI";
      "ai";
      "This book";
      " was written ";
      "not legal advice";
      "\"";
      "\xe2\x80\x9c";
      "\xe2\x80\x9e";
      "\xc2\xbb";
      "\xc2\xab";
      "\xe2\x80";
      "\xc3";
      "*";
      "_";
      "[";
      "](";
      ")";
      "[^1]";
      "[^1]: ";
      "![x";
      "<p>";
      "<!--";
      "-->";
      "```";
      "http://x";
      "\n";
      "\n\n";
      ". ";
      "? ";
      "sztuczn";
      "ej inteligencji";
      "Personen sind frei erfunden";
      "[insert";
      " ";
      "'";
    ]
  in
  let gen =
    QCheck2.Gen.(
      map (String.concat "")
        (list_size (int_range 0 80) (oneof [ oneof_list pieces; string_small ])))
  in
  Fennec_hunt_prop.forall ~count:500 gen (fun s ->
      let lines = List.length (String.split_on_char '\n' s) in
      List.for_all
        (fun lang ->
          List.for_all
            (fun (h : hit) -> h.line >= 1 && h.line <= lines)
            (scan ~lang ~fiction:true ~ai:false ~hedges:true s
            @ scan ~lang ~fiction:false ~ai:true ~hedges:false s))
        [ "en"; "de"; "pl" ])

let%test "case folds byte for byte across the book languages, the right quote an apostrophe" =
  fold "\xc3\x84HNLICHKEITEN \xc5\x81\xc3\x93D\xc5\xb9 \xc3\x89T\xc3\x89 I\xe2\x80\x99M \xc3\x97"
  = "\xc3\xa4hnlichkeiten \xc5\x82\xc3\xb3d\xc5\xba \xc3\xa9t\xc3\xa9 i'm \xc3\x97"

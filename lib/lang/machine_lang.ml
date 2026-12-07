(* The languages copy.machine knows beyond its language-agnostic features (section 13). The lists
   were drafted for Go lfm from the literature (Kobak et al. 2025, Juzek and Ward 2025, Wikipedia's
   Signs of AI writing, Graphite 2026) and checked by native-language review; the model weighs them
   from data, so an item people use too counts only as much as the data says. *)

type t = {
  fillers : string list;
  habits : string;
  gaps : string;
  negation : string list;
  correction : string list;
  participle : string;
  nominal : string list;
  person : string list;
}

(* Whole words or phrases in any script, matched in lowercased text: the boundaries take no
   characters, so neighbouring matches all count. *)
let words alternation = {|\b{start-half}(?:|} ^ alternation ^ {|)\b{end-half}|}

(* A pattern's literal letters, escapes (\S, \p{L}, \x{1F300}) left out: what must be lowercase. *)
let literal_letters p =
  let n = String.length p and b = Buffer.create (String.length p) in
  let rec go i =
    if i >= n then ()
    else if p.[i] = '\\' && i + 1 < n then
      let j = i + 2 in
      if j < n && p.[j] = '{' then
        match String.index_from_opt p j '}' with Some k -> go (k + 1) | None -> go j
      else go j
    else (
      Buffer.add_char b p.[i];
      go (i + 1))
  in
  go 0;
  Buffer.contents b

let suffixes stems plurals = List.concat_map (fun s -> List.map (fun p -> s ^ p) plurals) stems

let all =
  [
    ( "en",
      {
        fillers = [ "just"; "really"; "very"; "actually"; "think"; "know"; "would"; "could"; "might"; "maybe"; "probably"; "pretty"; "kind"; "sort"; "stuff"; "things"; "lot"; "i"; "me"; "my"; "i'm"; "i’m"; "i've"; "i’ve"; "i'd"; "i’d"; "though"; "anyway"; "still"; "even"; "quite"; "rather"; "perhaps"; "seem"; "seems"; "guess"; "bit" ];
        habits = words {|delv(?:e|es|ed|ing)|tapestry|testament to|underscor(?:e|es|ed|ing)|showcas(?:e|es|ed|ing)|multifaceted|pivotal|seamless(?:ly)?|robust|dependabl[ey]|quietly|leverag(?:e|es|ed|ing)|elevate[sd]?|unlock(?:s|ed|ing)?|empower(?:s|ed|ing)?|journey|game-changer|effortless(?:ly)?|tailored|streamline[sd]?|here(?:'|’)s (?:the thing|why|how|what)|the truth is|let(?:'|’)s (?:dive|explore|be honest)|in this (?:chapter|section|guide|post|article)|whether you(?:'|’)re|the good news|in short|crucial(?:ly)?|vital|essential|innovative|cutting-edge|emphasi[sz](?:e|es|ed|ing)|highlight(?:s|ed|ing)?|the result\?|the secret\?|ready to (?:start|get started|begin)\?|in today(?:'|’)s (?:fast-paced |digital |modern )?world|in this (?:guide|post|article),? (?:we(?:'|’)ll|you(?:'|’)ll)|let(?:'|’)s break (?:it|this) down|here(?:'|’)s everything you need to know|at its core|unlock the (?:full )?power of|it(?:'|’)s worth noting|in an increasingly|};
        gaps = words {|it(?:'|’)s not (?:just |only |about )?[^.!?]{1,40}[,;—–-] ?it(?:'|’)s|isn(?:'|’)t (?:just|about) [^.!?]{1,40}[.,;] ?it(?:'|’)s|more than (?:a|an|just) [^.!?]{1,30}[,;—–] ?it(?:'|’)s|not because [^.!?]{1,60} but because|};
        negation = [ "not"; "never"; "no"; "isn't"; "isn’t"; "aren't"; "aren’t"; "don't"; "don’t"; "doesn't"; "doesn’t"; "won't"; "won’t" ];
        correction = [ "It's"; "It’s"; "It is"; "That's"; "That’s"; "This is"; "Instead"; "Rather"; "What matters"; "The real" ];
        participle = {|,\s+\p{L}+ing\b{end-half}|};
        nominal = suffixes [ "tion"; "sion"; "ment"; "ness"; "ity"; "ance"; "ence"; "ism" ] [ ""; "s" ];
        person = [ "i"; "me"; "my"; "mine"; "we"; "us"; "our"; "you"; "your"; "yours"; "i'm"; "i’m"; "we're"; "we’re"; "you're"; "you’re"; "i've"; "i’ve" ];
      } );
    ( "de",
      {
        fillers = [ "doch"; "ja"; "mal"; "halt"; "eben"; "eigentlich"; "wohl"; "schon"; "irgendwie"; "vielleicht"; "ziemlich"; "ich"; "mir"; "mich"; "mein"; "meine"; "meinen"; "denn"; "nun"; "gar"; "etwa"; "eher"; "ganz"; "bisschen"; "sozusagen" ];
        habits = words {|zuverlässig\p{L}*|verlässlich\p{L}*|nahtlos\p{L}*|maßgeschneidert\p{L}*|mühelos\p{L}*|ganzheitlich\p{L}*|vielschichtig\p{L}*|facettenreich\p{L}*|eintauchen|entfalten|reise|spielend leicht|im handumdrehen|optimal\p{L}*|in diesem (?:kapitel|abschnitt|artikel|beitrag|ratgeber)|egal,? ob du|ob (?:anfänger|einsteiger) oder (?:profi|fortgeschritten\p{L}*)|genau (?:hier|dafür|deshalb)|kurz gesagt|die gute nachricht|entscheidend\p{L}*|maßgeblich\p{L}*|essenziell\p{L}*|zukunftsweisend\p{L}*|wegweisend\p{L}*|bahnbrechend\p{L}*|unverzichtbar\p{L}*|innovativ\p{L}*|betont|betonen|hervorheben|hebt hervor|unterstreicht|unterstreichen|beleuchten|herzstück|das ergebnis\?|das geheimnis\?|bereit\?|in der heutigen (?:schnelllebigen |digitalen )?welt|in diesem (?:beitrag|artikel|ratgeber) (?:erfährst du|erfahren sie|zeigen wir)|auf einen blick|der schlüssel (?:dazu|liegt)|ins spiel kommt|kommt \p{L}+ ins spiel|};
        gaps = words {|es geht nicht (?:nur |darum |um )[^.!?]{1,60}(?:es geht|sondern)|mehr als (?:ein|eine|nur) [^.!?]{1,30}[,;—–] ?(?:es|das) ist|};
        negation = [ "nicht"; "kein"; "keine"; "keinen"; "keinem"; "keiner"; "nie"; "niemals" ];
        correction = [ "Es ist"; "Das ist"; "Sondern"; "Es geht"; "Entscheidend ist"; "Was zählt"; "Stattdessen" ];
        participle = {|,\s+(?:wobei|womit|wodurch|was (?:zeigt|bedeutet|unterstreicht))\b{end-half}|};
        nominal = suffixes [ "ung"; "heit"; "keit"; "ität"; "ismus"; "schaft" ] [ ""; "en" ];
        person = [ "ich"; "mir"; "mich"; "mein"; "meine"; "meinen"; "meinem"; "meiner"; "wir"; "uns"; "unser"; "unsere"; "du"; "dir"; "dich"; "dein"; "deine"; "deinen"; "ihr"; "euch"; "euer"; "sie" ];
      } );
    ( "fr",
      {
        fillers = [ "bon"; "ben"; "bah"; "enfin"; "bref"; "franchement"; "carrément"; "tiens"; "voilà"; "hein"; "justement"; "plutôt"; "d'ailleurs"; "d’ailleurs"; "j'avoue"; "j’avoue"; "je"; "moi" ];
        habits = words {|incontournable\p{L}*|révolutionn\p{L}*|sur[- ]mesure|sans effort|en toute (?:simplicité|sérénité|tranquillité)|plongeons|plongez|au cœur de|véritable allié\p{L}*|un jeu d'enfant|à portée de (?:main|clic)|n'attendez plus|que vous soyez|dans ce (?:chapitre|article|guide)|la bonne nouvelle|en somme|en résumé|il est important de (?:noter|souligner)|fiable\p{L}*|fluide\p{L}*|optimis\p{L}*|booster|crucial\p{L}*|essentiel\p{L}*|fondamental\p{L}*|primordial\p{L}*|indéniable\p{L}*|holistique\p{L}*|innovant\p{L}*|souligne\p{L}*|mettre en (?:lumière|évidence)|met en (?:lumière|évidence)|pierre angulaire|le résultat \?|le secret \?|prêt\p{L}* à vous lancer \?|dans le monde d(?:'|’)aujourd(?:'|’)hui|en constante évolution|dans (?:cet article|ce guide)|il convient de noter|la clé réside dans|à l(?:'|’)ère du numérique|découvrez comment|};
        gaps = words {|il ne s'agit pas (?:seulement |simplement )?d[e'][^.!?]{1,60}mais d[e']|ce n'est pas (?:seulement |juste |qu')?[^.!?]{1,40}[,;—–] ?c'est|bien plus qu['e] [^.!?]{1,40}[,;—–] ?c'est|};
        negation = [ "pas"; "jamais"; "aucun"; "aucune"; "ne"; "n'"; "plus" ];
        correction = [ "C'est"; "C’est"; "Il s'agit"; "Il s’agit"; "Ce qui compte"; "En réalité"; "Au contraire"; "Plutôt" ];
        participle = {|,\s+(?:en )?\p{L}+ant\b{end-half}|};
        nominal = suffixes [ "tion"; "sion"; "ment"; "ité"; "ance"; "ence"; "isme" ] [ ""; "s" ];
        person = [ "je"; "j'"; "me"; "m'"; "moi"; "mon"; "ma"; "mes"; "nous"; "notre"; "nos"; "vous"; "votre"; "vos"; "tu"; "te"; "toi"; "ton"; "ta"; "tes" ];
      } );
    ( "es",
      {
        fillers = [ "pues"; "bueno"; "vamos"; "vaya"; "oye"; "mira"; "hombre"; "claro"; "igual"; "encima"; "total"; "tampoco"; "ojo"; "digamos"; "venga"; "yo" ];
        habits = words {|sin esfuerzo|a medida|imprescindible\p{L}*|sumérgete|potenci(?:a|ar|ará)\p{L}*|transform(?:a|ar)\p{L}* tu|viaje|aliado perfecto|de forma (?:sencilla|rápida y sencilla)|en un abrir y cerrar de ojos|ya sea que|tanto si eres|en este (?:capítulo|artículo|post)|la buena noticia|en resumen|es importante (?:destacar|señalar|tener en cuenta)|fiable\p{L}*|optimiz\p{L}*|sin complicaciones|crucial\p{L}*|fundamental\p{L}*|primordial\p{L}*|esencial\p{L}*|invaluable\p{L}*|holístic\p{L}*|innovador\p{L}*|vanguardia|sin fisuras|enfatiz\p{L}*|subraya\p{L}*|realza\p{L}*|cabe destacar|piedra angular|¿el resultado\?|¿el secreto\?|¿list[oa]s? para empezar\?|en el (?:mundo|panorama) actual|a continuación,? veremos|la clave está en|en la era digital|en un mundo cada vez más|descubre cómo|};
        gaps = words {|no se trata (?:solo |sólo )?de [^.!?]{1,60}sino de|no es (?:solo |sólo )?[^.!?]{1,40}[,;—–] ?es|más que un[a]? [^.!?]{1,40}[,;—–] ?es|};
        negation = [ "no"; "nunca"; "jamás"; "ni"; "tampoco" ];
        correction = [ "Es "; "Se trata"; "Lo que importa"; "En realidad"; "Sino"; "Al contrario" ];
        participle = {|,\s+\p{L}+(?:ando|iendo)\b{end-half}|};
        nominal = suffixes [ "ción"; "sión"; "miento"; "dad"; "ancia"; "encia"; "ismo" ] [ ""; "es"; "s" ];
        person = [ "yo"; "me"; "mi"; "mis"; "conmigo"; "nosotros"; "nosotras"; "nos"; "nuestro"; "nuestra"; "tú"; "te"; "ti"; "tu"; "tus"; "vosotros"; "usted"; "ustedes" ];
      } );
    ( "it",
      {
        fillers = [ "cioè"; "insomma"; "magari"; "mica"; "pure"; "allora"; "dunque"; "comunque"; "tipo"; "praticamente"; "appunto"; "ecco"; "beh"; "boh"; "mah"; "figurati"; "ormai"; "eppure"; "anzi"; "piuttosto"; "almeno"; "proprio"; "io" ];
        habits = words {|senza sforzo|su misura|imprescindibil\p{L}*|immergiti|potenzia\p{L}*|viaggio|alleato perfetto|in modo semplice|in un batter d'occhio|che tu sia|in questo (?:capitolo|articolo|post)|la buona notizia|in sintesi|è importante (?:notare|sottolineare)|affidabil\p{L}*|ottimizza\p{L}*|senza complicazioni|fondamental\p{L}*|crucial\p{L}*|essenzial\p{L}*|prezios\p{L}*|impeccabil\p{L}*|mirat\p{L}*|approfondit\p{L}*|olistic\p{L}*|innovativ\p{L}*|sottolinea\p{L}*|evidenzia\p{L}*|valorizza\p{L}*|pilastro|un vero e proprio|addentriamoci|il risultato\?|il segreto\?|pront[oa] a iniziare\?|nel (?:mondo di oggi|panorama attuale)|la chiave è|il segreto sta nel|ecco tutto quello che devi sapere|scopri come|in poche parole|};
        gaps = words {|non si tratta (?:solo )?di [^.!?]{1,60}ma di|non è (?:solo |soltanto )?[^.!?]{1,40}[,;—–] ?è|più di un[ao]? [^.!?]{1,40}[,;—–] ?è|};
        negation = [ "non"; "mai"; "né"; "nessun"; "nessuna" ];
        correction = [ "È "; "Si tratta"; "Quello che conta"; "In realtà"; "Piuttosto"; "Anzi" ];
        participle = {|,\s+\p{L}+(?:ando|endo)\b{end-half}|};
        nominal = suffixes [ "zione"; "zioni"; "sione"; "mento"; "menti"; "ità"; "anza"; "enza"; "ismo" ] [ "" ];
        person = [ "io"; "me"; "mi"; "mio"; "mia"; "miei"; "mie"; "noi"; "ci"; "nostro"; "nostra"; "tu"; "te"; "ti"; "tuo"; "tua"; "tuoi"; "voi"; "vi"; "vostro" ];
      } );
    ( "pt",
      {
        fillers = [ "aliás"; "enfim"; "né"; "pois"; "então"; "tipo"; "olha"; "aí"; "afinal"; "mesmo"; "bom"; "digamos"; "convenhamos"; "eu" ];
        habits = words {|sem esforço|sob medida|imprescindível|mergulh(?:e|ar)|potencializ\p{L}*|jornada|aliado perfeito|de forma (?:simples|rápida e simples)|num piscar de olhos|seja você|neste (?:capítulo|artigo|post)|a boa notícia|em resumo|é importante (?:destacar|ressaltar|notar)|confiável|otimiz\p{L}*|sem complicações|crucial\p{L}*|fundamental\p{L}*|essencial\p{L}*|primordial\p{L}*|inestimáve\p{L}*|holístic\p{L}*|inovador\p{L}*|enfatiz\p{L}*|ressalt\p{L}*|salient\p{L}*|vale (?:ressaltar|destacar)|pilar|o resultado\?|o segredo\?|pront[oa] para começar\?|no (?:mundo|cenário) atual|neste artigo,? vamos|uma ferramenta poderosa|em um mundo cada vez mais|descubra como|neste guia completo|};
        gaps = words {|não se trata (?:apenas |só )?de [^.!?]{1,60}mas (?:sim )?de|não é (?:só |apenas )?[^.!?]{1,40}[,;—–] ?é|mais do que um[a]? [^.!?]{1,40}[,;—–] ?é|};
        negation = [ "não"; "nunca"; "nem"; "jamais"; "nenhum"; "nenhuma" ];
        correction = [ "É "; "Trata-se"; "O que importa"; "Na verdade"; "Mas sim"; "Pelo contrário" ];
        participle = {|,\s+\p{L}+(?:ando|endo|indo)\b{end-half}|};
        nominal = suffixes [ "ção"; "ções"; "são"; "mento"; "mentos"; "dade"; "dades"; "ância"; "ência"; "ismo" ] [ "" ];
        person = [ "eu"; "me"; "mim"; "meu"; "minha"; "meus"; "minhas"; "nós"; "nos"; "nosso"; "nossa"; "tu"; "te"; "ti"; "teu"; "tua"; "você"; "vocês" ];
      } );
    ( "nl",
      {
        fillers = [ "toch"; "wel"; "gewoon"; "eigenlijk"; "even"; "nou"; "hoor"; "zeg"; "eens"; "juist"; "nogal"; "best"; "heus"; "immers"; "trouwens"; "overigens"; "sowieso"; "tja"; "kennelijk"; "blijkbaar"; "ergens"; "alsnog"; "helemaal"; "echt"; "ik" ];
        habits = words {|naadloos|moeiteloos|op maat|onmisbaar|duik (?:in|erin)|reis|ideale partner|(?:snel en )?eenvoudig en snel|in een handomdraai|of je nu|in dit (?:hoofdstuk|artikel|blog)|het goede nieuws|kortom|het is belangrijk om (?:op te merken|te benadrukken)|betrouwba\p{L}*|optimaa\p{L}*|zorgeloos|cruciaal|cruciale|essentieel|essentiële|wezenlijk\p{L}*|holistisch\p{L}*|innovatie[fv]\p{L}*|veelzijdig\p{L}*|benadruk\p{L}*|onderstre\p{L}*|belicht\p{L}*|hoeksteen|sleutelrol|het resultaat\?|het geheim\?|klaar om te beginnen\?|in (?:de huidige wereld|het huidige landschap)|in deze (?:gids|blogpost)|het mooie is|naar een hoger niveau|in een tijd waarin|ontdek hoe|};
        gaps = words {|het gaat niet (?:alleen |enkel )?om [^.!?]{1,60}maar om|het is niet (?:alleen |zomaar )?[^.!?]{1,40}[,;—–] ?het is|meer dan een [^.!?]{1,40}[,;—–] ?het is|};
        negation = [ "niet"; "geen"; "nooit"; "niemand" ];
        correction = [ "Het is"; "Het gaat"; "Wat telt"; "In werkelijkheid"; "Integendeel" ];
        participle = {|,\s+\p{L}+ende?\b{end-half}|};
        nominal = suffixes [ "ing"; "ingen"; "heid"; "heden"; "tie"; "ties"; "iteit"; "isme" ] [ "" ];
        person = [ "ik"; "me"; "mij"; "mijn"; "wij"; "we"; "ons"; "onze"; "jij"; "je"; "jou"; "jouw"; "jullie"; "u"; "uw" ];
      } );
    ( "pl",
      {
        fillers = [ "przecież"; "chyba"; "właśnie"; "niby"; "zresztą"; "nawet"; "raczej"; "pewnie"; "akurat"; "ponoć"; "podobno"; "jakby"; "wręcz"; "skądinąd"; "wiadomo"; "cóż"; "otóż"; "owszem"; "dopiero"; "generalnie"; "jakoś"; "ja" ];
        habits = words {|bezproblemow\p{L}*|bez wysiłku|na miarę|niezbędn\p{L}*|zanurz się|odkryj|podróż\p{L}*|idealn\p{L}* partner\p{L}*|w prosty sposób|w mgnieniu oka|niezależnie od tego,? czy|w tym (?:rozdziale|artykule|wpisie)|dobra wiadomość|podsumowując|warto (?:zauważyć|podkreślić)|niezawodn\p{L}*|optymaliz\p{L}*|kluczow\p{L}*|istotn\p{L}*|nieoceniony\p{L}*|kompleksow\p{L}*|holistyczn\p{L}*|innowacyjn\p{L}*|zaawansowan\p{L}*|podkreśl\p{L}*|uwypukl\p{L}*|zgłębia\p{L}*|filar\p{L}*|kamień węgielny|efekt\?|sekret\?|gotow[ya] (?:by|żeby) zacząć\?|w dzisiejszym (?:dynamicznym )?świecie|poniżej przedstawiamy|kluczowe jest to, że|w erze cyfrowej|przyjrzyjmy się|warto mieć na uwadze|};
        gaps = words {|nie chodzi (?:tylko |wyłącznie )?o [^.!?]{1,60}(?:ale|lecz) o|to nie (?:tylko |jedynie )?[^.!?]{1,40}[,;—–] ?to|to coś więcej niż|};
        negation = [ "nie"; "nigdy"; "ani"; "żaden"; "żadna" ];
        correction = [ "To jest"; "Chodzi"; "Liczy się"; "W rzeczywistości"; "Wręcz przeciwnie"; "Lecz" ];
        participle = {|,\s+\p{L}+(?:ąc|wszy)\b{end-half}|};
        nominal = suffixes [ "anie"; "enie"; "ość"; "ości"; "acja"; "acje"; "izm" ] [ "" ];
        person = [ "ja"; "mnie"; "mi"; "mój"; "moja"; "moje"; "my"; "nas"; "nam"; "nasz"; "nasza"; "ty"; "ciebie"; "cię"; "ci"; "twój"; "twoja"; "wy"; "was"; "wasz" ];
      } );
  ]
[@@ocamlformat "disable"]

let find lang = List.assoc_opt lang all

let%test "every pattern is lowercase, as the lowercased text it reads" =
  List.for_all
    (fun (_, l) ->
      List.for_all
        (fun p ->
          let x = literal_letters p in
          Lfm_base.Utf8.lowercase x = x)
        [ l.habits; l.gaps; l.participle ])
    all

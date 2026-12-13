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

(* Whole words or phrases in any script, matched in lowercased text (Tells.words). *)
let words alternation = Tells.words [ alternation ]

(* The habits are the language's tells (data/tells/<lang>.txt), shared with the copy rules and
   papers. *)
let habits lang = Tells.words (Option.get (Tells.find lang)).habits
let suffixes stems plurals = List.concat_map (fun s -> List.map (fun p -> s ^ p) plurals) stems

let all =
  [
    ( "en",
      {
        fillers = [ "just"; "really"; "very"; "actually"; "think"; "know"; "would"; "could"; "might"; "maybe"; "probably"; "pretty"; "kind"; "sort"; "stuff"; "things"; "lot"; "i"; "me"; "my"; "i'm"; "i’m"; "i've"; "i’ve"; "i'd"; "i’d"; "though"; "anyway"; "still"; "even"; "quite"; "rather"; "perhaps"; "seem"; "seems"; "guess"; "bit" ];
        habits = habits "en";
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
        habits = habits "de";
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
        habits = habits "fr";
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
        habits = habits "es";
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
        habits = habits "it";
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
        habits = habits "pt";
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
        habits = habits "nl";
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
        habits = habits "pl";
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

let%test "every pattern folds to ASCII, so names no capital letter" =
  List.for_all
    (fun (_, l) -> Fold.refused (Fold.patterns [ l.habits; l.gaps; l.participle ]) = [])
    all

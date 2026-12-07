(* The shared copy engine's rules and tells, generated from Go lfm's internal/slop/rules.json and
   tells.json: the same patterns (Go RE2 syntax), thresholds, reasons, fixes and examples. *)

type rule = {
  id : string;
  language : string;  (** [any], [en] or [de]. *)
  error : bool;
  pattern : string;
  reason : string;
  fix : string;
  example : string;  (** Text the rule must report. *)
  quiet : string;  (** Nearby text it must not. *)
  min : int;
  kind : string;  (** [""], [sentence], [source], [dash], [duplicate] or [rhythm]. *)
}

type tell = { min : int; keys : string list; pattern : string }

let rules =
  [
    { id = "copy.reveal"; language = "any"; error = false; pattern = "(?:\\b(?:it'?s|this is) not [^.!?;:]{1,60}[.,;—–]\\s*(?:it'?s|this is)\\b|\\b(?:nicht|kein(?:e|en|em|er|es)?) [^.!?;:]{1,60},\\s*sondern\\b)"; reason = "A contrast reveal substitutes a slogan for a claim"; fix = "State the positive claim directly."; example = "It's not a course, it's a kit."; quiet = "The kit includes six worksheets."; min = 1; kind = "" };
    { id = "copy.negative-list"; language = "any"; error = false; pattern = "\\b(?:no|without|kein\\p{L}*|ohne) [^,.;!?]{1,30},\\s*(?:no|without|kein\\p{L}*|ohne) [^,.;!?]{1,30},\\s*(?:(?:and|und|or|oder) )?(?:no|without|kein\\p{L}*|ohne)\\b"; reason = "Repeated negatives create a stock sales rhythm"; fix = "Name what the buyer receives."; example = "No fluff, no jargon, no distractions."; quiet = "No milk, please."; min = 1; kind = "" };
    { id = "copy.superlative"; language = "de"; error = false; pattern = "\\b(?:atemberaubend|malerisch|einzigartig|traumhaft|unvergesslich|idyllisch|zauberhaft|faszinierend|spektakulär|unvergleichlich|unschlagbar|erstklassig)\\p{L}*\\b"; reason = "An empty superlative replaces a concrete detail"; fix = "Describe the observable feature."; example = "Eine traumhafte Aussicht."; quiet = "Juwelier Kaufmann am Hafen."; min = 1; kind = "" };
    { id = "copy.hype"; language = "en"; error = false; pattern = "\\b(?:world[- ]class|best[- ]in[- ]class|unbeatable|unparalleled)\\b"; reason = "A hype claim needs a concrete comparison"; fix = "Give the measured difference and its source."; example = "World-class service."; quiet = "Service from 9 to 17."; min = 1; kind = "" };
    { id = "copy.food-filler"; language = "de"; error = false; pattern = "\\b(?:vielseitig|kulinarisch)\\p{L}*\\b"; reason = "Food filler says little about the food"; fix = "Name the dish, ingredient or preparation."; example = "Kulinarische Vielfalt."; quiet = "Kartoffeln mit Quark."; min = 1; kind = "" };
    { id = "copy.trailing-clause"; language = "any"; error = false; pattern = ",\\s*(?:(?:making|ensuring|enabling|creating)\\b[^.!?]{3,80}|(?:was|wodurch)\\b[^.!?]{3,70}\\bmacht)\\s*[.!?]"; reason = "A trailing benefit clause adds a generic conclusion"; fix = "State a specific consequence in its own sentence."; example = "It saves the file, making work effortless."; quiet = "It saves the file, then closes."; min = 1; kind = "" };
    { id = "copy.triad"; language = "any"; error = false; pattern = "\\b\\p{L}+(?:ig|lich|bar|sam|los|voll|isch|haft|ful|less|ive|able|ous|al), \\p{L}+(?:ig|lich|bar|sam|los|voll|isch|haft|ful|less|ive|able|ous|al),? (?:und|and) \\p{L}+(?:ig|lich|bar|sam|los|voll|isch|haft|ful|less|ive|able|ous|al)\\b"; reason = "An adjective triad adds rhythm without evidence"; fix = "Keep the property that matters and explain it."; example = "Reliable, useful and powerful."; quiet = "Apples, pears and plums."; min = 1; kind = "" };
    { id = "copy.comma-chain"; language = "any"; error = false; pattern = ",\\s*(?:die|der|das|dass|wenn|weil|wobei|wodurch|which|who|while|because)\\b[^,.!?]{8,}"; reason = "Three chained subordinate clauses obscure the claim"; fix = "Split the sentence at the change of subject."; example = "Das Haus, das direkt am Hafen steht, die Gäste lange beherbergt, weil es seit Jahren geöffnet bleibt."; quiet = "Das Haus, das am Hafen steht, hat vier Zimmer."; min = 3; kind = "sentence" };
    { id = "copy.unsourced-number"; language = "any"; error = false; pattern = "\\b\\d+(?:[.,]\\d+)?\\s*(?:%|prozent|percent) (?:der|aller|of) (?:unternehmen|firmen|teams|kunden|befragten|companies|customers|teams)\\b"; reason = "A population percentage has no nearby attribution"; fix = "Link the study and name its date and sample."; example = "80% of companies use this."; quiet = "According to the survey, 80% of companies use this."; min = 1; kind = "source" };
    { id = "copy.emoji"; language = "any"; error = false; pattern = "[\\x{1F300}-\\x{1FAFF}\\x{2600}-\\x{26FF}\\x{2705}\\x{2728}]"; reason = "An emoji can substitute decoration for a claim"; fix = "Use words that state the meaning."; example = "Buy now 🚀"; quiet = "Buy the workbook."; min = 1; kind = "" };
    { id = "copy.internal-leak"; language = "any"; error = true; pattern = "\\b(?:as an ai language model|ignore (?:all )?previous instructions|insert (?:the )?system prompt here)\\b|/workspace/[a-z0-9_/-]+"; reason = "Generation instructions or workspace paths leaked into copy"; fix = "Remove the internal instruction or path before publishing."; example = "As an AI language model, I cannot answer."; quiet = "The agent monitors CPU use."; min = 1; kind = "" };
    { id = "copy.german-dash"; language = "de"; error = false; pattern = ""; reason = "An English em dash interrupts German prose"; fix = "Use a comma, colon or full stop."; example = "Das Haus — direkt am Hafen."; quiet = "Zimmer 13—14."; min = 1; kind = "dash" };
    { id = "copy.duplicate-sentence"; language = "any"; error = false; pattern = ""; reason = "A long sentence repeats in the same document"; fix = "Keep it once and link to the explanation."; example = "The workbook includes six exercises for planning each week with your team. The workbook includes six exercises for planning each week with your team."; quiet = "The workbook includes six exercises for planning each week with your team."; min = 1; kind = "duplicate" };
    { id = "copy.rhythm"; language = "any"; error = false; pattern = ""; reason = "Six consecutive sentences have the same length"; fix = "Combine related claims and vary length where the meaning calls for it."; example = "We plan the next week. You write the first task. They make the next choice. We check the final list. You start the next step. They read the last page."; quiet = "We plan next week. Write down the tasks that need a decision before Friday."; min = 1; kind = "rhythm" };
    { id = "copy.filler"; language = "any"; error = false; pattern = "\\b(?:here's the thing|without further ado|in conclusion|in diesem (?:artikel|ratgeber|beitrag)|alles, was du wissen musst|für jeden geschmack etwas|das gewisse etwas|abseits des trubels|kulinarische reise|rundum[- ]sorglos|im handumdrehen|spielend leicht)\\b"; reason = "A stock introduction or filler phrase delays the useful detail"; fix = "Start with the specific fact or action."; example = "Here's the thing: it works."; quiet = "The guide explains the export format."; min = 1; kind = "" };
    { id = "copy.vague-source"; language = "any"; error = false; pattern = "\\b(?:studies show|experts (?:say|agree)|studien (?:zeigen|belegen)|experten (?:sagen|empfehlen|sind sich einig))\\b"; reason = "An unnamed authority makes the claim hard to verify"; fix = "Name and link the study or expert."; example = "Studies show that it works."; quiet = "According to the 2025 survey, studies show a decline."; min = 1; kind = "source" };
  ]
[@@ocamlformat "disable"]

let tells =
  [
    { min = 1; keys = [ "today" ]; pattern = "in today'?s (?:fast[- ]paced|digital|modern|ever[- ](?:changing|evolving)|competitive|busy) (?:world|age|landscape|era|economy)" };
    { min = 1; keys = [ "ever" ]; pattern = "in (?:an|the|this) ever[- ](?:evolving|changing) (?:world|landscape|field|market)" };
    { min = 1; keys = [ "unlock" ]; pattern = "unlock (?:the (?:full )?(?:power|potential)|your (?:full |true )?potential)" };
    { min = 1; keys = [ "unleash" ]; pattern = "unleash (?:the|your) (?:full )?(?:power|potential|creativity|inner)" };
    { min = 1; keys = [ "elevate" ]; pattern = "elevate your (?:\\w+ )?(?:game|experience|brand|business|skills|workflow|routine|style)" };
    { min = 1; keys = [ "next level" ]; pattern = "take (?:your|it) (?:\\w+ ){0,3}to the next level" };
    { min = 1; keys = [ "game" ]; pattern = "game[- ]chang(?:er|ing)" };
    { min = 1; keys = [ "look no further" ]; pattern = "look no further" };
    { min = 1; keys = [ "goodbye" ]; pattern = "say goodbye to" };
    { min = 1; keys = [ "delv" ]; pattern = "delv(?:e|es|ing) (?:into|deeper)" };
    { min = 1; keys = [ "testament" ]; pattern = "(?:is|stands as|serves as) a testament to" };
    { min = 1; keys = [ "seamless" ]; pattern = "seamless(?:ly)? (?:experience|integration|integrat\\w+|workflow|journey|solution|blend)" };
    { min = 1; keys = [ "harness" ]; pattern = "harness(?:es|ing)? the (?:full )?(?:power|potential)" };
    { min = 1; keys = [ "embark" ]; pattern = "embark (?:on|upon) (?:a|an|your) (?:\\w+ )?(?:journey|adventure|quest)" };
    { min = 1; keys = [ "navigat" ]; pattern = "navigat(?:e|ing) the (?:complexities|intricacies|ins and outs)" };
    { min = 1; keys = [ "realm" ]; pattern = "in the realm of" };
    { min = 1; keys = [ "note"; "remember"; "mention" ]; pattern = "it'?s (?:important|worth|crucial|essential) to (?:note|remember|mention)" };
    { min = 1; keys = [ "whether" ]; pattern = "whether you'?re an? [^.,;:!?]{1,30} or an?" };
    { min = 1; keys = [ "cutting" ]; pattern = "cutting[- ]edge (?:technology|solutions?|tools?|platform|features?|ai)" };
    { min = 1; keys = [ "state" ]; pattern = "state[- ]of[- ]the[- ]art (?:technology|solutions?|platform)" };
    { min = 1; keys = [ "the way you" ]; pattern = "(?:revolutioni[sz]e|transform) the way you" };
    { min = 1; keys = [ "supercharge" ]; pattern = "supercharge your" };
    { min = 1; keys = [ "empower" ]; pattern = "empower(?:s|ing)? (?:you|your|businesses|teams|individuals) to" };
    { min = 1; keys = [ "we understand" ]; pattern = "we understand (?:how|that) [^.!?]{0,40}(?:overwhelming|frustrating|stressful|daunting|challenging)" };
    { min = 1; keys = [ "nestled" ]; pattern = "nestled (?:in|among|between) the" };
    { min = 1; keys = [ "tapestry" ]; pattern = "(?:rich|vibrant|intricate) tapestry" };
    { min = 1; keys = [ "dive" ]; pattern = "(?:let'?s|ready to) dive (?:in|into|deeper)" };
    { min = 1; keys = [ ". no " ]; pattern = "no (?:\\w+)\\. no (?:\\w+)\\. (?:just|only)" };
    { min = 1; keys = [ "heutigen" ]; pattern = "in der heutigen (?:schnelllebigen |digitalen |modernen )?(?:welt|zeit)" };
    { min = 1; keys = [ "zeitalter" ]; pattern = "im (?:digitalen|heutigen) zeitalter" };
    { min = 1; keys = [ "in der" ]; pattern = "in einer (?:welt|zeit), in der" };
    { min = 1; keys = [ "tauchen" ]; pattern = "tauchen sie (?:tiefer )?ein" };
    { min = 1; keys = [ "level"; "stufe" ]; pattern = "(?:auf das|aufs|auf ein|auf die) (?:nächste|neues|nächstes) (?:level|stufe)" };
    { min = 1; keys = [ "nahtlos" ]; pattern = "nahtlos(?:e|en|er)? (?:integration|integriert|erlebnis|zusammenarbeit|übergang|einfügen)" };
    { min = 1; keys = [ "es ist" ]; pattern = "es ist (?:wichtig|erwähnenswert|entscheidend) zu (?:beachten|erwähnen|wissen)" };
    { min = 1; keys = [ "oder" ]; pattern = "ob (?:anfänger|einsteiger|neuling) oder (?:profi|experte|fortgeschrittene)" };
    { min = 1; keys = [ "entfesseln" ]; pattern = "entfesseln sie" };
    { min = 1; keys = [ "potenzial" ]; pattern = "(?:schöpfen sie|entfalten sie) (?:das|ihr) (?:volle[sn]? )?potenzial" };
    { min = 1; keys = [ ". kein" ]; pattern = "kein(?:e)? [a-zäöüß]+\\. kein(?:e)? [a-zäöüß]+\\. (?:nur|einfach|sondern)" };
    { min = 2; keys = [ "mühelos" ]; pattern = "mühelos\\p{L}*" };
    { min = 2; keys = [ "nahtlos" ]; pattern = "nahtlos\\p{L}*" };
    { min = 2; keys = [ "maßgeschneidert" ]; pattern = "maßgeschneidert\\p{L}*" };
    { min = 2; keys = [ "ganzheitlich" ]; pattern = "ganzheitlich\\p{L}*" };
    { min = 2; keys = [ "innovativ" ]; pattern = "innovativ\\p{L}*" };
    { min = 2; keys = [ "revolutionär" ]; pattern = "revolutionär\\p{L}*" };
    { min = 2; keys = [ "entdecken sie" ]; pattern = "entdecken sie" };
    { min = 2; keys = [ "effortless" ]; pattern = "effortless(?:ly)?" };
    { min = 2; keys = [ "revolutionary" ]; pattern = "revolutionary" };
    { min = 2; keys = [ "holistic" ]; pattern = "holistic" };
    { min = 2; keys = [ "not " ]; pattern = "not (?:just|only|merely) (?:a |an |the )?[^.!?;:]{1,60}?[,;—–-]? but" };
    { min = 2; keys = [ "nicht nur" ]; pattern = "nicht nur [^.!?;:]{1,60}?,? sondern (?:auch)?" };
  ]
[@@ocamlformat "disable"]

(* The shared copy engine's rules, generated from Go lfm's internal/slop/rules.json: the same
   patterns (Go RE2 syntax), thresholds, reasons, fixes and examples. The vocabulary of tells,
   copy.filler and copy.vague-source is Lfm_lang.Tells', shared with copy.machine and papers. *)

type language = Any | En | De

type kind =
  | Phrase of string
  | Sourced of string
  | Clauses of { pattern : string; min : int }
  | Dash
  | Emoji
  | Duplicate
  | Rhythm

type rule = {
  id : string;
  language : language;
  error : bool;
  kind : kind;
  reason : string;
  fix : string;
  example : string;  (** Text the rule must report. *)
  quiet : string;  (** Nearby text it must not. *)
}

type tell = { min : int; pattern : string }

let rules =
  [
    { id = "copy.reveal"; language = Any; error = false; kind = Phrase "(?:\\b(?:it'?s|this is) not [^.!?;:]{1,60}[.,;—–]\\s*(?:it'?s|this is)\\b|\\b(?:nicht|kein(?:e|en|em|er|es)?) [^.!?;:]{1,60},\\s*sondern\\b)"; reason = "A contrast reveal substitutes a slogan for a claim"; fix = "State the positive claim directly."; example = "It's not a course, it's a kit."; quiet = "The kit includes six worksheets." };
    { id = "copy.negative-list"; language = Any; error = false; kind = Phrase "\\b(?:no|without|kein\\p{L}*|ohne) [^,.;!?]{1,30},\\s*(?:no|without|kein\\p{L}*|ohne) [^,.;!?]{1,30},\\s*(?:(?:and|und|or|oder) )?(?:no|without|kein\\p{L}*|ohne)\\b"; reason = "Repeated negatives create a stock sales rhythm"; fix = "Name what the buyer receives."; example = "No fluff, no jargon, no distractions."; quiet = "No milk, please." };
    { id = "copy.superlative"; language = De; error = false; kind = Phrase "\\b(?:atemberaubend|malerisch|einzigartig|traumhaft|unvergesslich|idyllisch|zauberhaft|faszinierend|spektakulär|unvergleichlich|unschlagbar|erstklassig)\\p{L}*\\b"; reason = "An empty superlative replaces a concrete detail"; fix = "Describe the observable feature."; example = "Eine traumhafte Aussicht."; quiet = "Juwelier Kaufmann am Hafen." };
    { id = "copy.hype"; language = En; error = false; kind = Phrase "\\b(?:world[- ]class|best[- ]in[- ]class|unbeatable|unparalleled)\\b"; reason = "A hype claim needs a concrete comparison"; fix = "Give the measured difference and its source."; example = "World-class service."; quiet = "Service from 9 to 17." };
    { id = "copy.food-filler"; language = De; error = false; kind = Phrase "\\b(?:vielseitig|kulinarisch)\\p{L}*\\b"; reason = "Food filler says little about the food"; fix = "Name the dish, ingredient or preparation."; example = "Kulinarische Vielfalt."; quiet = "Kartoffeln mit Quark." };
    { id = "copy.trailing-clause"; language = Any; error = false; kind = Phrase ",\\s*(?:(?:making|ensuring|enabling|creating)\\b[^.!?]{3,80}|(?:was|wodurch)\\b[^.!?]{3,70}\\bmacht)\\s*[.!?]"; reason = "A trailing benefit clause adds a generic conclusion"; fix = "State a specific consequence in its own sentence."; example = "It saves the file, making work effortless."; quiet = "It saves the file, then closes." };
    { id = "copy.triad"; language = Any; error = false; kind = Phrase "\\b\\p{L}+(?:ig|lich|bar|sam|los|voll|isch|haft|ful|less|ive|able|ous|al), \\p{L}+(?:ig|lich|bar|sam|los|voll|isch|haft|ful|less|ive|able|ous|al),? (?:und|and) \\p{L}+(?:ig|lich|bar|sam|los|voll|isch|haft|ful|less|ive|able|ous|al)\\b"; reason = "An adjective triad adds rhythm without evidence"; fix = "Keep the property that matters and explain it."; example = "Reliable, useful and powerful."; quiet = "Apples, pears and plums." };
    { id = "copy.comma-chain"; language = Any; error = false; kind = Clauses { pattern = ",\\s*(?:die|der|das|dass|wenn|weil|wobei|wodurch|which|who|while|because)\\b[^,.!?]{8,}"; min = 3 }; reason = "Three chained subordinate clauses obscure the claim"; fix = "Split the sentence at the change of subject."; example = "Das Haus, das direkt am Hafen steht, die Gäste lange beherbergt, weil es seit Jahren geöffnet bleibt."; quiet = "Das Haus, das am Hafen steht, hat vier Zimmer." };
    { id = "copy.unsourced-number"; language = Any; error = false; kind = Sourced "\\b\\d+(?:[.,]\\d+)?\\s*(?:%|prozent|percent) (?:der|aller|of) (?:unternehmen|firmen|teams|kunden|befragten|companies|customers|teams)\\b"; reason = "A population percentage has no nearby attribution"; fix = "Link the study and name its date and sample."; example = "80% of companies use this."; quiet = "According to the survey, 80% of companies use this." };
    { id = "copy.emoji"; language = Any; error = false; kind = Emoji; reason = "An emoji can substitute decoration for a claim"; fix = "Use words that state the meaning."; example = "Buy now 🚀"; quiet = "Buy the workbook." };
    { id = "copy.internal-leak"; language = Any; error = true; kind = Phrase "\\b(?:as an ai language model|ignore (?:all )?previous instructions|insert (?:the )?system prompt here)\\b|/workspace/[a-z0-9_/-]+"; reason = "Generation instructions or workspace paths leaked into copy"; fix = "Remove the internal instruction or path before publishing."; example = "As an AI language model, I cannot answer."; quiet = "The agent monitors CPU use." };
    { id = "copy.german-dash"; language = De; error = false; kind = Dash; reason = "An English em dash interrupts German prose"; fix = "Use a comma, colon or full stop."; example = "Das Haus — direkt am Hafen."; quiet = "Zimmer 13—14." };
    { id = "copy.duplicate-sentence"; language = Any; error = false; kind = Duplicate; reason = "A long sentence repeats in the same document"; fix = "Keep it once and link to the explanation."; example = "The workbook includes six exercises for planning each week with your team. The workbook includes six exercises for planning each week with your team."; quiet = "The workbook includes six exercises for planning each week with your team." };
    { id = "copy.rhythm"; language = Any; error = false; kind = Rhythm; reason = "Six consecutive sentences have the same length"; fix = "Combine related claims and vary length where the meaning calls for it."; example = "We plan the next week. You write the first task. They make the next choice. We check the final list. You start the next step. They read the last page."; quiet = "We plan next week. Write down the tasks that need a decision before Friday." };
    { id = "copy.filler"; language = Any; error = false; kind = Phrase (Lfm_lang.Tells.words (Lfm_lang.Tells.union (fun t -> t.stock))); reason = "A stock introduction or filler phrase delays the useful detail"; fix = "Start with the specific fact or action."; example = "Here's the thing: it works."; quiet = "The guide explains the export format." };
    { id = "copy.vague-source"; language = Any; error = false; kind = Sourced (Lfm_lang.Tells.words (Lfm_lang.Tells.union (fun t -> t.unsourced))); reason = "An unnamed authority makes the claim hard to verify"; fix = "Name and link the study or expert."; example = "Studies show that it works."; quiet = "According to the 2025 survey, studies show a decline." };
  ]
[@@ocamlformat "disable"]

(* The tells live with the other languages' vocabulary in Lfm_lang.Tells. *)
let tells =
  List.map (fun pattern -> { min = 1; pattern }) (Lfm_lang.Tells.union (fun t -> t.tells))
  @ List.map (fun pattern -> { min = 2; pattern }) (Lfm_lang.Tells.union (fun t -> t.repeated))

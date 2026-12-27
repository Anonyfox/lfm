(* The shared copy engine's rules, from Go lfm's internal/slop/rules.json: the same thresholds,
   reasons and fixes. Their words are the language packs' (Lfm_lang.Pack), built into a pattern per
   language; the vocabulary of tells, copy.filler and copy.vague-source is Lfm_lang.Tells', shared
   with copy.machine and papers. *)

type words = string -> string list

type kind =
  | Phrase of (words -> string)
  | Unless of { pattern : words -> string; except : words -> string }
  | Sourced of (words -> string)
  | Clauses of { pattern : words -> string; min : int }
  | Dash
  | Emoji
  | Duplicate
  | Rhythm

type rule = {
  id : string;
  error : bool;
  kind : kind;
  reason : string;
  fix : string;
  examples : (string * string * string) list;
}

type tell = { min : int; pattern : string }

let any l = "(?:" ^ String.concat "|" l ^ ")"
let words = Lfm_lang.Pack.words

(* "No fluff, no jargon, no distractions": three negative items, the last after a comma, "and" or
   both ("bez X, bez Y i bez Z"). *)
let negative_list w =
  let n = any (w "negation") and c = any (w "conjunction") in
  Printf.sprintf {|\b%s [^,.;!?]{1,30},\s*%s [^,.;!?]{1,30}(?:,\s*(?:%s )?|\s+%s )%s\b|} n n c c n

(* Three adjectives, by their endings, the last after "and". *)
let triad w =
  let a = {|\p{L}+|} ^ any (w "adjective") in
  Printf.sprintf {|\b%s, %s,? %s %s\b|} a a (any (w "conjunction")) a

let rules =
  [
    { id = "copy.reveal"; error = false; kind = Unless { pattern = (fun w -> words (w "reveal")); except = (fun w -> words (w "reveal-except")) }; reason = "A contrast reveal substitutes a slogan for a claim"; fix = "State the positive claim directly.";
      examples = [ ("en", "It's not a course, it's a kit.", "The kit includes six worksheets."); ("de", "Das ist kein Kurs, sondern ein Werkzeug.", "Nicht nur schnell, sondern auch günstig."); ("fr", "Ce n'est pas un cours, c'est une méthode.", "Le kit contient six fiches."); ("es", "No es un gasto, sino una inversión.", "No solo es rápido, sino también barato.") ] };
    { id = "copy.negative-list"; error = false; kind = Phrase negative_list; reason = "Repeated negatives create a stock sales rhythm"; fix = "Name what the buyer receives.";
      examples = [ ("en", "No fluff, no jargon, no distractions.", "No milk, please."); ("pl", "Bez lania wody, bez żargonu i bez rozpraszaczy.", "Bez mleka, proszę."); ("de", "Kein Abo, keine Werbung und keine Ablenkung.", "Kein Abo, aber eine Werbung.") ] };
    { id = "copy.superlative"; error = false; kind = Phrase (fun w -> words (w "superlative")); reason = "An empty superlative replaces a concrete detail"; fix = "Describe the observable feature.";
      examples = [ ("de", "Eine traumhafte Aussicht.", "Juwelier Kaufmann am Hafen."); ("en", "A breathtaking view.", "The view from the harbour."); ("it", "Una vista mozzafiato.", "La vista dal porto.") ] };
    { id = "copy.hype"; error = false; kind = Phrase (fun w -> words (w "hype")); reason = "A hype claim needs a concrete comparison"; fix = "Give the measured difference and its source.";
      examples = [ ("en", "World-class service.", "Service from 9 to 17."); ("fr", "Un service de classe mondiale.", "Un service de 9 h à 17 h.") ] };
    { id = "copy.food-filler"; error = false; kind = Phrase (fun w -> words (w "food")); reason = "Food filler says little about the food"; fix = "Name the dish, ingredient or preparation.";
      examples = [ ("de", "Kulinarische Vielfalt.", "Kartoffeln mit Quark."); ("en", "Culinary delights await.", "Potatoes with quark."); ("nl", "Culinaire hoogstandjes.", "Aardappelen met kwark.") ] };
    { id = "copy.trailing-clause"; error = false; kind = Phrase (fun w -> {|,\s*|} ^ any (w "benefit") ^ {|\s*[.!?]|}); reason = "A trailing benefit clause adds a generic conclusion"; fix = "State a specific consequence in its own sentence.";
      examples = [ ("en", "It saves the file, making work effortless.", "It saves the file, then closes."); ("de", "Es speichert die Datei, was die Arbeit mühelos macht.", "Es speichert die Datei und schließt dann."); ("pt", "Ele salva o arquivo, tornando o trabalho mais simples.", "Ele salva o arquivo e depois fecha.") ] };
    { id = "copy.triad"; error = false; kind = Phrase triad; reason = "An adjective triad adds rhythm without evidence"; fix = "Keep the property that matters and explain it.";
      examples = [ ("en", "Reliable, useful and powerful.", "Apples, pears and plums."); ("de", "Zuverlässig, nützlich und kraftvoll.", "Äpfel, Birnen und Pflaumen."); ("pl", "Proste, szybkie i niezawodne.", "Jabłka, gruszki i śliwki."); ("fr", "Intuitif, créatif et économique.", "Pommes, poires et prunes.") ] };
    { id = "copy.comma-chain"; error = false; kind = Clauses { pattern = (fun w -> {|,\s*|} ^ any (w "subordinator") ^ {|\b[^,.!?]{8,}|}); min = 3 }; reason = "Three chained subordinate clauses obscure the claim"; fix = "Split the sentence at the change of subject.";
      examples = [ ("de", "Das Haus, das direkt am Hafen steht, die Gäste lange beherbergt, weil es seit Jahren geöffnet bleibt.", "Das Haus, das am Hafen steht, hat vier Zimmer."); ("en", "The house, which stands by the harbour, which has hosted guests for years, because it stays open all winter.", "The house, which stands by the harbour, has four rooms."); ("it", "La casa, che si trova al porto, che ospita viaggiatori da anni, perché resta aperta tutto l'anno.", "La casa, che si trova al porto, ha quattro stanze.") ] };
    { id = "copy.unsourced-number"; error = false; kind = Sourced (fun w -> words [ any (w "percent") ^ " " ^ any (w "population") ]); reason = "A population percentage has no nearby attribution"; fix = "Link the study and name its date and sample.";
      examples = [ ("en", "80% of companies use this.", "According to the survey, 80% of companies use this."); ("de", "80 % der Unternehmen nutzen das.", "Laut der Umfrage nutzen 80 % der Unternehmen das."); ("es", "El 80 % de las empresas lo usa.", "Según la encuesta, el 80 % de las empresas lo usa."); ("pl", "80% firm z tego korzysta.", "Według badania GUS 80% firm z tego korzysta.") ] };
    { id = "copy.emoji"; error = false; kind = Emoji; reason = "An emoji can substitute decoration for a claim"; fix = "Use words that state the meaning.";
      examples = [ ("en", "Buy now 🚀", "Buy the workbook."); ("fr", "Achetez maintenant 🚀", "Achetez le cahier.") ] };
    { id = "copy.internal-leak"; error = true; kind = Phrase (fun _ -> {|\b(?:as an ai language model|ignore (?:all )?previous instructions|insert (?:the )?system prompt here)\b|/workspace/[a-z0-9_/-]+|} ^ "|" ^ Lfm_lang.Residue.pattern); reason = "Generation instructions, workspace paths or a chat assistant's markers leaked into copy"; fix = "Remove it before publishing; cite a source with a link of your own.";
      examples = [ ("en", "As an AI language model, I cannot answer.", "The agent monitors CPU use."); ("de", "Der Umsatz stieg um 12 %. :contentReference[oaicite:0]{index=0}", "Der Umsatz stieg um 12 %, laut Jahresbericht [3]."); ("fr", "Le prix a baissé. citeturn0search3", "Au tour 0, la recherche commence."); ("es", "[cite_start]El taller abre en mayo. [cite: 12]", "El taller abre en mayo [12]."); ("it", "Vedi /workspace/site/index.html per i dettagli.", "Vedi la pagina dei dettagli.") ] };
    { id = "copy.german-dash"; error = false; kind = Dash; reason = "An English em dash interrupts German prose"; fix = "Use a comma, colon or full stop.";
      examples = [ ("de", "Das Haus — direkt am Hafen.", "Zimmer 13—14."); ("en", "", "The house — right by the harbour.") ] };
    { id = "copy.duplicate-sentence"; error = false; kind = Duplicate; reason = "A long sentence repeats in the same document"; fix = "Keep it once and link to the explanation.";
      examples = [ ("en", "The workbook includes six exercises for planning each week with your team. The workbook includes six exercises for planning each week with your team.", "The workbook includes six exercises for planning each week with your team.") ] };
    { id = "copy.rhythm"; error = false; kind = Rhythm; reason = "Six consecutive sentences have the same length"; fix = "Combine related claims and vary length where the meaning calls for it.";
      examples = [ ("en", "We plan the next week. You write the first task. They make the next choice. We check the final list. You start the next step. They read the last page.", "We plan next week. Write down the tasks that need a decision before Friday.") ] };
    { id = "copy.filler"; error = false; kind = Phrase (fun _ -> words (Lfm_lang.Tells.union (fun t -> t.stock))); reason = "A stock introduction or filler phrase delays the useful detail"; fix = "Start with the specific fact or action.";
      examples = [ ("en", "Here's the thing: it works.", "The guide explains the export format.") ] };
    { id = "copy.vague-source"; error = false; kind = Sourced (fun _ -> words (Lfm_lang.Tells.union (fun t -> t.unsourced))); reason = "An unnamed authority makes the claim hard to verify"; fix = "Name and link the study or expert.";
      examples = [ ("en", "Studies show that it works.", "According to the 2025 survey, studies show a decline."); ("fr", "Des études montrent que cela marche.", "Selon l'enquête Ifop de 2024, des études montrent un recul.") ] };
  ]
[@@ocamlformat "disable"]

(* The tells live with the other languages' vocabulary in Lfm_lang.Tells. *)
let tells =
  List.map (fun pattern -> { min = 1; pattern }) (Lfm_lang.Tells.union (fun t -> t.tells))
  @ List.map (fun pattern -> { min = 2; pattern }) (Lfm_lang.Tells.union (fun t -> t.repeated))

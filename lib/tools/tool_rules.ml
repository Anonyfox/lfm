(* What lfm tools report besides the checks' own findings (rewrite/tools.md). *)
open Lfm_base

let input =
  Rule.define "tools.input" "A tool's input is one it can read."
    ~help:
      "Errors when the file, folder, URL or stdin a tool was given cannot be read, is not the kind \
       of input the tool takes, or exceeds lfm's limits (8 MiB a file, 32 MiB in all, 512 pages). \
       Nothing was done. The message says which and why."

let output =
  Rule.define "tools.output" "A tool writes where it is told to."
    ~help:
      "Errors when a tool cannot write its result: -o names a folder that cannot be made, a file \
       that cannot be written, or a single file for several results. Nothing was written."

let score =
  Rule.define "tools.score" "Every Lighthouse score meets the --min it was given."
    ~help:
      "Errors when lfm tools score is given --min and a page scores below it in a category, or the \
       category could not be scored. The exit code is then 1, so a pipeline stops. The failing \
       audits above say what to fix."

let critical =
  Rule.define "tools.critical" "Critical CSS is verified before it is given."
    ~help:
      "Errors when lfm tools critical cannot give a page's critical CSS: the page links no \
       stylesheet, a stylesheet did not load, or the page laid out with only the critical rules \
       shows a different first screen (the message names the element, the width and what moved). \
       Nothing is written then: a critical stylesheet that changes the first screen would ship a \
       broken first paint."

let slop =
  Rule.define "tools.slop" "Prose does not read as generated."
    ~help:
      "Errors when lfm tools slop estimates that a text shares the habits of generated prose \
       (score 50 or more, or the --max it was given). The estimate is calibrated so that about 1 \
       to 2 % of human texts flag. The signals and passages it names are where to rewrite."

let shot =
  Rule.define "tools.shot" ~severity:Severity.Warning "Screenshots show the page whole."
    ~help:
      "Warns when lfm tools shot cannot show part of a page as browsers would: the page is taller \
       than the image format holds and was cut, or it uses something lfm's engine does not draw \
       exactly yet (named in the message)."

let image =
  Rule.define "tools.image" "Every image a tool is given becomes the variants asked for."
    ~help:
      "Errors when lfm tools images or icons cannot read or encode an image: a format it does not \
       read, a corrupt file, or an icon source smaller than 512 px. The message names the file."

let inspect =
  Rule.define "tools.inspect" ~severity:Severity.Warning "A selector matches what it is meant to."
    ~help:
      "Warns when lfm tools inspect is given a selector that matches nothing on the page, or one \
       browsers would not read as a selector. The fix names the page's classes and ids nearest to \
       what was written."

let read =
  Rule.define "tools.read" ~severity:Severity.Warning
    "Prose keeps the reader with it: it moves, it resists, it feels."
    ~help:
      "Warns when lfm tools read finds fiction past the outer 2.5 % of human fiction of the same \
       language on two judged measures or more: calm words throughout (intensity), little that \
       stands against anything (contrast), a mood that never swings, a story whose passages say \
       much the same (pace), time signposted again and again, restating, or sentences far shorter \
       than human ones. Validated by leaving out whole books: no warning on 353 held-out human \
       chapters. Each finding names the passage to redraft; the numbers are for diagnosis, not \
       targets. Prose measures are shown until validated the same way."

(* The rules of lfm migrate (rewrite/migrate.md 8): each is a reason the migration cannot be written
   as it stands, or (variant) a choice it leaves to the agent. *)
open Lfm_base

let nested =
  Rule.define "migrate.nested" "No Go lfm project sits inside another one."
    ~help:
      "Errors when a folder with a Go lfm.json lies inside another Go project's folder, such as a \
       copy made for review. Pages never contain pages, and a copy claims its parent's URL. Delete \
       the copy (git keeps it), then migrate."

let duplicate =
  Rule.define "migrate.duplicate" "Each page's URL belongs to one Go project."
    ~help:
      "Errors when two Go projects declare the same url. A site has one page per URL, and lfm \
       migrate places each page by its URL. Delete the stale project or correct its url, then \
       migrate."

let collision =
  Rule.define "migrate.collision" "A migrated page's folder is free."
    ~help:
      "Errors when the folder a page's URL names already exists and is not that page's own old \
       folder. lfm migrate never writes into files it did not make. Move the folder away, then \
       migrate."

let config =
  Rule.define "migrate.config" "Every Go config value has a place in the new config."
    ~help:
      "Errors when a Go lfm.json value cannot move as lfm migrate's table says: a data key that is \
       also an lfm key, a checkout that names no URL, a field the new config has no place for, a \
       value of the wrong shape. Moving it anyway would lose or change what the page says. Rename, \
       move or remove the value in the Go project as the message says, then migrate."

let template =
  Rule.define "migrate.template" "Every Go template construct translates."
    ~help:
      "Errors when a Go template uses something lfm's templates cannot say the same way: a \
       variable changed inside a loop and read after it, a printf verb other than %s, %d and %v, a \
       function Go lfm did not offer. Rewrite that spot in the Go template so it says the same \
       more simply, then migrate."

let render =
  Rule.define "migrate.render" "The migrated page renders what the old output shows."
    ~help:
      "Errors when the migrated page's body differs from the old output/ of its Go project: \
       visible text, links, media, form controls or landmarks. The translation is wrong there, or \
       the old output is stale. Compile the Go project with Go lfm and migrate again, or report \
       the page to lfm."

let variant =
  Rule.define "migrate.variant" ~severity:Severity.Warning
    "Copies of one partial across pages are one component."
    ~help:
      "Warns when copies of a partial differ between pages after translation in ways migrate \
       cannot merge. Copies that differ only in which link is marked current (aria-current on it, \
       or a marked element in its place), in relative links, or in up to four attribute values or \
       texts become one component with those as inputs; copies whose element structure differs do \
       not. Then the version most pages share becomes the shared component, and each page whose \
       copy differs keeps its own copy written into the page; the finding names those pages. Make \
       them call the shared component, passing what differs as inputs, and remove the copies."

let write =
  Rule.define "migrate.write" "lfm migrate --write changes only what git can undo."
    ~help:
      "Errors when --write is refused or fails: the folder is not in a git repository, its tree \
       has uncommitted changes, or a file could not be moved. git is the undo of a migration, so \
       every change must start from a commit. Commit or stash the changes (git init first if \
       needed), then run lfm migrate --write again; after a failure, git restore . and git clean \
       bring the project back."

let deliverable =
  Rule.define "migrate.deliverable" ~severity:Severity.Warning
    "A migrated deliverable keeps every decision Go's files held."
    ~help:
      "Warns when a deliverable's Go files held something its new format has no place for, or \
       where Go and the new lfm sell it differently: a printable's concept (its Buyer, Promise and \
       Contents belong in the page's concept.md now), a listing Go used for shops beside the page, \
       a book's concept in Go's sections. lfm migrate moves what has one right answer and names \
       the rest. Make the decision the message names, then compile."

let rules = [ nested; duplicate; collision; config; template; render; variant; deliverable; write ]

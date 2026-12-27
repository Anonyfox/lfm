# Rule reference

Written from the rule catalogue by `LFM_UPDATE_DOCS=1 dune test lib/cli`; edit the rule's definition, not this file. `lfm rules` lists the same 414 rules, `lfm rules <id>` explains one, and `lfm rules <former-id>` says where a rule of Go lfm went.

An error stops the output from being written; a warning is reported, and a page is done with none (`--strict-warnings` exits 1 on them). `rules` in `lfm.json` sets a rule's level by ID.

## a11y

### `a11y.aria` (warn)

ARIA states use valid tokens and numbers, and custom widgets expose their state.

Warns for ARIA states with tokens they do not take, non-numeric or out-of-range values, and custom checkboxes, radios, switches, sliders or comboboxes that do not expose their checked, current or expanded state. Assistive technology then announces nothing or the wrong state. Use the native control, or keep the state attribute current.

### `a11y.controls` (warn)

Buttons, links, fields, dialogs and informative roles have an accessible name.

Warns when a control or a role that needs a name has none: no text, no label, no aria-label or aria-labelledby. Screen readers then announce "button" or "link" and nothing else. Give it visible text, a native <label>, aria-label or aria-labelledby; a placeholder or the current value is not a name.

### `a11y.focus` (warn)

Keyboard focus order, autofocus and focusability match what is visible and clickable.

Warns for invalid or positive tabindex, several autofocus targets in one scope, focusable elements inside aria-hidden content, custom controls a keyboard cannot reach, and click handlers on elements that are not controls. Keyboard users then cannot reach or operate what a mouse can. Use native buttons and links, tabindex 0 or -1 only, and one autofocus per dialog.

### `a11y.images` (warn)

Images, image maps and image inputs have alt text that describes them.

Warns for an image without an alt attribute, alt text that names a file or just says "image", and different images sharing one alt text. Screen readers read the alt; without it they read the file name, and a repeated description hides what differs. Describe what a visitor would miss without the image; write alt="" for a decorative one.

### `a11y.link-purpose` (warn)

Links with the same name lead to the same place.

Warns when links with the same accessible name lead to different destinations. People who list a page's links (screen reader users do) cannot tell them apart. Name each link by where it goes or what it does; a short visible label can carry the full name in aria-label.

### `a11y.relationships` (error)

Labels, form owners, datalists, popovers and table headers point at the right kind of element.

Errors when a label points at an element that cannot be labelled or wraps a second control, when form names an element that is not a form, list one that is not a datalist, popovertarget one without popover, or headers a cell that is not a th in the same table. The relationship then does nothing, so fields go unlabelled and controls unwired. Point each attribute at the element kind it expects.

## agent

### `agent.selftest` (error)

Every harness adapter passes its offline self-test.

Errors when lfm agent status finds an adapter whose hooks do not install, reinstall, report and remove as they should in a throwaway home, or whose feedback is not the JSON its harness reads. The harness would then get no feedback, or a broken config. Report it to lfm; the harness has likely changed its hook format.

## assets

### `assets.css` (error)

The page's CSS compiles.

Errors when Lightning CSS cannot parse or bundle a stylesheet: a syntax error, an @import that cannot be resolved, or a file outside the site. A broken stylesheet does not ship. Fix the CSS at the line given.

### `assets.css-dropped` (warn)

Browsers apply all of the page's CSS.

Warns for CSS that parses but that browsers would ignore: an unknown property or value, a broken selector (which takes the rest of its rule with it). The page looks other than its stylesheet says. Fix or remove the CSS at the line given.

### `assets.hint` (warn)

A resource hint names a file that ships at an address of its own.

Warns for a <link rel=preload>, prefetch or modulepreload whose href names a local file that ships at no address of its own: the page's CSS and JavaScript (bundled or inlined), an image shipped in sized variants or inline, or a file nothing else uses. lfm removes such a hint, since it would make visitors fetch a missing or unused file; a hint to a file that ships is pointed at its address. Delete the hint: lfm loads the page's CSS and JavaScript itself, and the first image of a page loads early with fetchpriority="high" on its <img>.

### `assets.image` (error)

Every image reads and encodes.

Errors when an image is empty, cannot be decoded, or cannot be encoded into the formats lfm ships. The page would show a broken image. Export the image again as JPEG, PNG or WebP.

### `assets.inject` (error)

A page with CSS or JavaScript has a <head> and a <body> for them.

Errors when a page has CSS but no <head> to link it from, or JavaScript but no <body> to load it in. The page would ship without its styles or scripts. Give page.html the missing element.

### `assets.js` (error)

The page's scripts bundle.

Errors when esbuild cannot bundle a script: a syntax error, an import that cannot be resolved, or CSS imported from JavaScript. A broken script does not ship. Fix the script at the line given.

### `assets.missing` (error)

Every file a page references exists.

Errors when a page, component or stylesheet references a local file that does not exist or cannot be read. Visitors would get a missing image, download or font. Add the file there, or fix the path: it is relative to the file it is written in.

### `assets.outside` (error)

Every referenced file is inside the site.

Errors when a reference leads outside the site's folder, into lfm's own output or cache, or through a symlink out of the site. Such a file would not ship with the site, or would ship a build artefact. Move or copy the file into the site and reference it there.

### `assets.warning` (warn)

The page's scripts bundle without warnings.

Warns for what esbuild flags in a script that still bundles: code that likely does not do what it says, such as a comparison that is always false or a duplicate key. Check the script at the line given.

## book

### `book.author` (warn)

A book sold in stores names its author.

Warns when a book with a listing.md has no author in the concept's Book section or in deliverables.book.author: stores print the name on every listing. Ask the owner; never invent one.

### `book.bleed` (warn)

Plan text stays in the plan.

Warns when a chapter repeats six or more words in a row from concept.md, beyond names and titles. Plan wording in prose reads as a summary of the plan, not a scene. Write the moment the row describes in the chapter's own words.

### `book.canon` (warn)

Every name in the book is one the plan knows.

Warns when a chapter uses a capitalised name mid-sentence that is not in Cast, Canon or the ledger and is not a common word of the language: a new person or place nobody planned, or a misspelling. Add it to Canon, or correct it.

### `book.chapter` (error)

Each chapter is the one its row plans.

Errors when a chapter file is missing for a written row, its title differs from the row's, or its length is outside its target's band (both too short and too long). Write the chapter its row describes, or change the row first. Who is on stage is book.chapter-cast's.

### `book.chapter-cast` (warn)

Everyone a chapter's row puts on stage appears in it.

Warns when a name the row puts on stage never appears in the chapter: the plan and the chapter disagree about who is there. Bring them in, or take them off the row.

### `book.concept` (error)

The book's concept is complete in its one format.

Errors when deliverables/book/concept.md is missing a section, a field or a table column of its format, when the Arc's beats are missing or out of order, or when a chapter row lacks what changes, what resists or who is on stage. The concept is the plan every chapter is written from; a gap in it becomes a gap in the book. Fill the part named.

### `book.config` (error)

The book's settings say how it sells.

Errors when deliverables.book's sell is not shops, page, bundle or free, or its offer names no offer or prices a free book. A book sells in stores by default (sell: shops); sell: page puts its EPUB and PDF on an unlisted download page behind the checkout, free on a public page, bundle only inside the page's bundle. Set the key the finding names.

### `book.cover` (error)

A book sold in stores has a cover they accept.

Errors when a finished book with a listing.md has no images/cover.jpg or .png, one lfm cannot read, or one smaller than 1000 by 1600 pixels. Every store refuses a book without a cover and shows it first. Design it as a page and shoot it: lfm tools shot cover.html --width 1600 -o images/cover.png. Sharpness and shape are book.cover-quality's.

### `book.cover-quality` (warn)

The cover is as sharp and as shaped as stores show it and paperbacks print it.

Warns when the cover is below 1600 by 2560 pixels, far from that 1:1.6 shape, or prints below 300 dpi on the paperback's front. Stores show it soft, crop or pad it, and print shows the pixels. Shoot it again at the size the finding names.

### `book.epub` (error)

The EPUB stores accept is built.

Errors when the book's EPUB would fail the checks stores run (EPUBCheck), each under EPUBCheck's message ID: an image a chapter shows is not in images/ or a link points at no chapter (RSC-007), a footnote has no definition (RSC-012), an id repeats (RSC-005); and the package lfm writes, its mimetype, manifest, spine and navigation (PKG, OPF, RSC-001). Apple, Kobo and Google refuse such files. Fix the chapter named; report a package problem to lfm.

### `book.evidence` (error)

Every fact the plan relies on has a source.

Errors when a research ID the concept cites does not exist, or, in nonfiction, when a Canon fact has no source (a research ID or a link). A fact without a source is a guess the reader pays for. Cite it, write invented for a composite case, or mark it Open: for the owner.

### `book.ledger` (error)

The ledger keeps up with the chapters.

Errors when a written chapter has no ledger row, a row names someone its chapter never mentions, a thread is closed that was never opened, or, at the end, a thread is still open without being marked open on purpose. The ledger is the book's memory between chapters; a wrong one makes the next chapter contradict the last.

### `book.matter` (error)

Front and back matter is listed and short where it must be.

Errors when a Matter row names a file that does not exist or does not start with its # heading. How long a front note runs is book.matter-length's.

### `book.matter-length` (warn)

Notes before chapter one are short.

Warns when a note in the front matter runs past 150 words: readers skip long notes before chapter one. Say it in a few lines.

### `book.plan` (warn)

The plan plans; it does not write the book.

Warns when the concept is longer than a tenth of the book's word target, when a chapter row runs past 60 words, or when a row quotes a line of dialogue. Writers given a script copy it: dictated lines, mandated gestures and fact lists show up verbatim in the chapters. Say what changes and what resists; leave the words to the chapter.

### `book.reader` (warn)

The prose keeps the reader with it: it moves, it resists, it feels.

Warns when a chapter of fiction lies past the outer 2.5 % of human fiction on two of the reader model's judged measures (lfm tools read): calm words throughout, little that resists, a mood that never swings, a story that stays in place, time signposted again and again, restating, very short sentences. Nonfiction's measures are shown until validated. Redraft the passage named; the numbers are for diagnosis, not targets. In every chapter it also warns for the tells of generated text every deliverable's prose is read for: stock phrases, words that mark it, constructions repeated.

### `book.sources` (warn)

Numbers, studies and quotes say where from.

Warns, in nonfiction, when a paragraph gives a number, a study or a quotation with no link and no footnote. Readers check; a claim they cannot trace costs the whole book trust, and one that sends them away to read the source costs the flow. Cite at the claim with a footnote, or link the words the claim rests on, and state the fact itself in the text.

## build

### `build.engine` (error)

lfm's linked engines answer every request.

Errors when one of lfm's engines (CSS, scripts, images, HTML, styles) fails internally instead of answering. This is a bug in lfm, not in the site; the work that engine does was not done. Report it to lfm with the file the message names.

### `build.failed` (error)

The output is written whole, and one compile runs at a time.

Errors when lfm cannot write the output, or another compile of the same site holds its lock. Nothing was published: the last good output stays live. Check that the output folder is writable and has space, or wait for the other compile to finish.

### `build.leftover` (warn)

The previous output is removed completely after a publish.

Warns when the new output is live but lfm could not remove all of the output it replaced, usually because something holds a file open or a permission forbids it. The site is published correctly; only disk space is lost. Remove the folder the message names by hand; the next compile also tries again.

### `build.stale` (warn)

The checked output is what its source builds now.

Warns when lfm check reads a site's output folder whose files differ from what its source compiles to now: changed, added or removed files. The checks then judged an older site than the one in the source. Run lfm compile, then check again.

## bundle

### `bundle.config` (error)

A bundle holds two or more deliverables and says how it sells.

Errors when deliverables.bundle has no name, holds fewer than two deliverables (its units, or every deliverable of the page when it names none), names a unit the page or the site does not have, sells other than page, shops or free, prices a free bundle, or names an offer that is not in offers; and when a deliverable's sell is bundle but no bundle holds it. A unit is a kind of this page ("deck") or of another page ("/guides/sourdough/book"). A misconfigured bundle sells nothing.

## check

### `check.read` (error)

lfm check reads the target within its limits.

Errors when lfm check cannot read its target: a folder or file that does not exist or cannot be opened, a URL that does not answer, or more than its limits (8 MiB a file, 32 MiB of pages in all). Nothing else was checked. Point lfm check at the built page or the site's output folder.

## commerce

### `commerce.checkout` (error)

Checkout links are public https addresses buyers can open.

Errors for a checkout link that is not an absolute public https URL, holds credentials or spaces, is a placeholder, is a Stripe API or Dashboard URL, or has a query Stripe cannot read. Buyers who click it cannot pay. Paste the live Payment Link's url from Stripe into the offer's checkout.

### `commerce.config` (warn)

Each offer has a sku, a name and a checkout link of its own.

Warns for an offer without sku, name or checkout, a sku with control characters, Stripe IDs without their prefix (prod_, price_, plink_), and two offers sharing one checkout link. Without them the checks cannot match the offer, and a shared link sends buyers to one product for two offers. Give each offer its own sku and Payment Link, and copy IDs exactly from Stripe.

### `commerce.discovery` (warn)

Each offer shows its checkout link, its price and its Schema.org Offer.

Warns when an offer's checkout link is never a usable <a href> on the page as it loads (missing, hidden, inert, in a template or aria-disabled), when a fixed price is not written with its currency in the visible text, and when a fixed-price offer has no Offer in the JSON-LD. Buyers need a direct path to pay, and search engines and assistants need the price in the page. Link the checkout, write the price, and describe the offer in jsonld with the same sku.

### `commerce.fields` (error)

An offer's Stripe custom fields stay within what Stripe accepts.

Errors for an offer's stripe.customFields that Stripe rejects: more than three fields, keys that repeat or are not letters and digits, labels that are not custom text up to 100 characters, types other than text, numeric or dropdown, lengths outside 0 to 255, and dropdowns without 1 to 200 distinct options. A field Stripe rejects breaks the Payment Link or asks buyers the wrong question. Copy the Payment Link's custom_fields, or omit them.

### `commerce.legal` (warn)

A page that sells links the owner's privacy policy, and a German one an Impressum.

Warns when a page with declared offers or a Stripe checkout link has no visible link to a privacy policy (privacy, Datenschutz…), and, on a German page, none to an Impressum. Selling without them is unlawful in the EU and Germany and makes a careful buyer stop. Link the owner's pages, typically in the footer; legal text comes from the owner, never from the page's author.

### `commerce.offer-data` (warn)

JSON-LD Offers state one price with its currency; BuyActions point at checkout.

Warns for an Offer price that is not one machine-readable decimal, an empty or different priceCurrency, a fixed-price offer's Offer without price or currency, an Offer with only one of the two, and a BuyAction without a target or with another target than its offer's checkout. Incomplete facts make search engines skip the offer or show it wrong. Write both from the offer's config.

### `commerce.payment-link` (warn)

Payment Links are live, lasting and carry only what Stripe reads.

Warns for test-mode Payment Links, Checkout Session URLs (they expire), unexpected Payment Link paths, #fragments, query parameters Stripe drops, rejects or does not read, repeated parameters, an amount prefill on a fixed price, and checkout used as a form target or download. Each can charge in test mode, break later, or lose what the link was meant to carry. Use the live Payment Link with documented parameters, linked by a plain <a href>.

### `commerce.price` (error)

Offer prices are whole minor units in a currency code.

Errors when price.currency is not a three-letter code, and when ISK or UGX amounts are not divisible by 100 (Stripe charges them in hundredths). amountMinor is what Stripe charges: 1290 for 12.90 EUR, 1290 for 1290 JPY; a wrong one publishes a price checkout does not charge. Copy it from the Stripe Price.

### `commerce.price-unchecked` (warn)

Offer prices can be checked: both halves, in a currency lfm knows.

Warns when an offer's price lacks amountMinor or currency, or names a currency whose minor units lfm does not know. lfm then cannot compare the price with the page's text and structured data. Declare both, from the Stripe Price, or omit price for a quote.

### `commerce.secrets` (error)

No Stripe secret, restricted or webhook key in config or in what ships.

Errors when a value shaped like a Stripe sk_, rk_ or whsec_ key appears in lfm.json, in a page, or in a shipped JS, CSS, JSON, SVG or text file; the report never prints the value. Anyone can read a published key and charge, refund or read the account. Remove it, keep it on a server, and roll the key in Stripe; public pk_ keys and object IDs are fine.

### `commerce.sku` (error)

No two offers share a sku.

Errors when two offers of a page declare the same sku. The sku is how structured data, checkout and reports tell offers apart; sharing it attaches one offer's price to the other. Give each sellable unit its own sku, and make bundles and variants offers of their own.

### `commerce.structured-data` (error)

JSON-LD prices are what checkout charges.

Errors for a negative Offer price, an Offer price that differs from its offer's amountMinor in the same currency, and a BuyAction target that is not a public https address. A search result showing one price while checkout charges another costs trust and breaks merchant policies. Derive price and target in jsonld from the offer's config: "{{ page.offers.kit.checkout }}".

## component

### `component.missing` (error)

Every component folder holds its template.

Errors when a folder in _shared/ has no template of its own name (_shared/card/ without card.html). Pages calling the component would fail to render. Add the template, or remove the folder.

### `component.name` (error)

Every component's folder name can be called from a template.

Errors when a folder in _shared/ has a name a template cannot call: names are lowercase identifiers (lowercase letters, digits and underscores), and none may clash with a name templates already use. Rename the folder and its files as the message suggests, and the calls to it.

## concept

### `concept.defaults` (warn)

concept.md avoids the palette, type and imagery defaults of generated pages.

Warns when the declared palette uses the stock indigo or violet accents or holds no pair readable as text, when a typeface comes from the generator display roster or one stock sans does everything, and when the page plans no imagery. These defaults make a page read as generated before anyone reads a word. Choose from the research instead; when the subject truly calls for one, say why in the Source column and set this rule to off in rules.

### `concept.deliverables` (error)

Every product the page sells is planned in concept.md from the research.

Errors when the page sells a deliverable (a folder in deliverables/) that concept.md does not plan: its Deliverables section needs a ### block per deliverable with a Spark (the product's organizing idea, from a detail of the buyer's world, citing a voice), a Device (the visual mark from the Spark that recurs on every page), a Better line (what buyers miss in the products they have, citing research) and at least two obvious versions struck with a reason. A product planned from no research is the typical product; its look comes from the concept's Palette and Type.

### `concept.evidence` (warn)

concept.md cites existing research, broadly enough to stand on it.

Warns when concept.md cites research IDs that do not exist, cites too little of the research the page stands on (a third of the voices up to 20, three platforms, five peers), or a site's concept cites one page's research. A concept that cites a handful of quotes from one source is the builder's taste with footnotes. Cite the voices and peers that support each decision, and collect more research first when the files are thin.

### `concept.fidelity` (warn)

The built page holds to its concept: typefaces, palette, imagery and copy.

Warns when the built page drifts from its concept.md: a typeface set on its text that the Type table does not declare, or one it declares that nothing uses; colours outside the declared palette (tints of a declared colour pass, translucent black or white only as shading); fewer images than the Imagery table plans; a phrase the Copy section says to avoid in the page's own copy (quotations exempt); a phrase it says to use that the page never says. The concept is the brief: change it first, with a changelog entry, then the page.

### `concept.format` (warn)

concept.md has every section of the lfm-design format, each holding a decision.

Warns when concept.md misses a section of the lfm-design format or a section does not hold its decision in the expected shape: cited list items, the axes, palette, type and imagery tables, numbered directions marked chosen or struck, the motion fields, and for balanced and immersive pages the media, moment and interaction each Spine section brings. Implementation reads this file as its only brief, so a missing or malformed section is a decision nobody made. Fix the named line to match the format lfm skills design prints; facts and Source cells cite research IDs, web sources or relative Markdown links to files inside the site.

### `concept.ground` (error)

The concept's palette has no warm off-white.

Errors when a declared palette colour is a warm off-white (OKLCH L at least 0.88, chroma 0.004 to 0.045, hue 45 to 115 degrees). Cream and beige grounds read as generated. Use white, cool or neutral grey, dark, or a saturated colour from the subject.

### `concept.open` (warn)

The concept, plans and listings have no questions left open for the owner.

Warns for every "Open: <question>" in concept.md, a product's plan (a book's concept.md) or a listing.md: facts only the owner can supply, such as the price or the deliverable, and content that must be sourced before building. Implementation must not invent these. Answer each with the owner or the sources, replace the line with the decision, and compile again.

## config

### `config.duplicate-key` (error)

Each key is set once in a JSON object.

Errors when one JSON object in a config file sets the same key twice. Only one value would count, and which one is easy to misread. Keep one.

### `config.invalid` (error)

Every config file and value can be read.

Errors when a config file is not valid JSON, cannot be read, or holds a value of the wrong type or shape for its key. The page cannot be built from it. Fix the file at the key and line given; docs/config.md describes every key.

### `config.loosened` (error)

A page only tightens the limits its site sets.

Errors when a page's lfm.json loosens a limit the site's lfm-root.json sets: a higher budget, a lower rule level, or null that removes a setting. Sites set the floor and pages may only raise it. Remove the key from the page, or change it for every page in lfm-root.json.

### `config.retired` (error)

No config or project keeps Go lfm's retired format.

Errors when an lfm.json or lfm-root.json holds a key only Go lfm read (schemaVersion, data, urls, links, footer, build), or a folder is a Go lfm project (lfm.json beside index.html.tmpl, no page.html). lfm does not read them, so what they say would quietly stop applying. The message says where each key went; lfm migrate moves a whole Go project.

### `config.unknown-key` (error)

lfm config is asked for a key the page has.

Errors when lfm config is asked for a key the page's effective config does not have. Check the key's spelling; lfm config without a key lists every key the page has.

### `config.unused` (warn)

Every config key is read by lfm or a template.

Warns for a config key that lfm does not know and no template reads, or a rule level that names no rule. It is likely misspelt, so the setting it was meant for does not apply. Fix the name (the message suggests the nearest), or remove the key.

## copy

### `copy.actions` (warn)

Links and buttons say what happens, not just "Learn more".

Warns for links, buttons and summaries whose whole name is a generic label such as "Learn more", "Click here", "Get started", "Submit", "Mehr erfahren" or "Absenden"; longer names that include such words pass. Visitors scanning the page and assistants choosing an action cannot tell what these do or cost. Name the next step and its outcome, and say when it leads to payment.

### `copy.avoided` (warn)

Copy avoids the wording the project discourages.

Warns for copy that matches a copyBans entry in lfm.json with severity warning. The project prefers other wording here. Replace it, using the entry's hint, or change copyBans.

### `copy.banned` (error)

Copy avoids the wording the project bans.

Errors for copy that matches a copyBans entry in lfm.json with severity error: a phrase (whole words) or a regex, optionally only inside a CSS selector. The project decided it never wants this wording. Replace it, using the entry's hint, or change copyBans.

### `copy.cadence` (warn)

Headings do not repeat the "Two words. Two more." beat.

Warns when two or more different headings of a page are built only of short sentences with full stops: two or more sentences of at most six words each. One such heading can be a decision; repeated, it is the slogan rhythm generated pages share, and it says little about the offer. Say in one sentence what the section holds, and keep the beat for the one line that earns it. Mark a deliberate one with data-reason.

### `copy.comma-chain` (warn)

Three chained subordinate clauses obscure the claim.

Warns when copy shows this: Three chained subordinate clauses obscure the claim. Split the sentence at the change of subject.

### `copy.config` (error)

copyBans, copyRequires and copyAllow say what they mean.

Errors for a copyBans, copyRequires or copyAllow entry lfm cannot apply: a missing or doubled phrase, regex or snippet, a regex or selector lfm cannot read, a count that contradicts itself, an unknown severity or rule. An entry that cannot be applied would silently check nothing. Fix the entry at the key the finding names; docs/config.md lists every field.

### `copy.cross-page` (warn)

Pages say their own sentences, not the same ones.

Warns when a sentence or heading of nine words or more appears on two or more pages; case, whitespace, punctuation and numbers are ignored. Repeated template copy hides what distinguishes each page, and search engines treat such pages as near duplicates. Write what is true of each page alone. Shared components (_shared/) and header, footer and navigation landmarks are left out.

### `copy.duplicate-sentence` (warn)

A long sentence repeats in the same document.

Warns when copy shows this: A long sentence repeats in the same document. Keep it once and link to the explanation.

### `copy.emoji` (warn)

An emoji can substitute decoration for a claim.

Warns when copy shows this: An emoji can substitute decoration for a claim. Use words that state the meaning.

### `copy.filler` (warn)

A stock introduction or filler phrase delays the useful detail.

Warns when copy shows this: A stock introduction or filler phrase delays the useful detail. Start with the specific fact or action.

### `copy.food-filler` (warn)

Food filler says little about the food.

Warns when copy shows this: Food filler says little about the food. Name the dish, ingredient or preparation.

### `copy.german-dash` (warn)

An English em dash interrupts German prose.

Warns when German copy shows this: An English em dash interrupts German prose. Use a comma, colon or full stop.

### `copy.hype` (warn)

A hype claim needs a concrete comparison.

Warns when copy shows this: A hype claim needs a concrete comparison. Give the measured difference and its source.

### `copy.internal-leak` (error)

Generation instructions, workspace paths or a chat assistant's markers leaked into copy.

Errors when copy shows this: Generation instructions, workspace paths or a chat assistant's markers leaked into copy. Remove it before publishing; cite a source with a link of your own.

### `copy.machine` (error)

The copy does not read as generated prose.

Errors when a page's own copy shares the measurable habits of text language models write: an estimate over windows of about 500 words from 30 features (sentence and paragraph rhythm, punctuation, vocabulary, the habits of current models in 8 languages, and how predictable the text is from generated and from human prose), calibrated so that about 1% of human writing from sources it never saw is flagged. Visitors and search engines increasingly discount such copy, and the people the page sells to recognise it. Rewrite the passages it names in your own words, with the facts only you know. It reads running prose (blocks of ten words or more that hold a sentence), not headings, labels or buttons; quotations, code, shared components and copy under data-reason are left out. A flag is an estimate, not proof; justify copy that is yours with data-reason.

### `copy.negative-list` (warn)

Repeated negatives create a stock sales rhythm.

Warns when copy shows this: Repeated negatives create a stock sales rhythm. Name what the buyer receives.

### `copy.placeholder` (warn)

No template filler is left in the page.

Warns for lorem ipsum, TODO, TBD and FIXME markers, "your headline here", [insert …] filler and labels of a picture still to come ("Photo placeholder: …", "Foto folgt", in 8 languages) in visible text, alternative text, the title and the description metadata. Filler that ships reads as an unfinished or generated page, and search and share previews show it first. Replace each with the real content, or remove the empty frame; code and file names are left alone.

### `copy.required` (error)

Each page holds the copy and markup the project requires.

Errors when a page does not hold a copyRequires entry of lfm.json, with severity error, the number of times it asks for: a phrase or regex in the copy (optionally inside a selector), or a snippet or regex in the HTML (optionally before </head> or </body>). Required copy and integrations must survive every change to the page. Add or remove occurrences, or change copyRequires.

### `copy.reveal` (warn)

A contrast reveal substitutes a slogan for a claim.

Warns when copy shows this: A contrast reveal substitutes a slogan for a claim. State the positive claim directly.

### `copy.rhythm` (warn)

Six consecutive sentences have the same length.

Warns when copy shows this: Six consecutive sentences have the same length. Combine related claims and vary length where the meaning calls for it.

### `copy.superlative` (warn)

An empty superlative replaces a concrete detail.

Warns when copy shows this: An empty superlative replaces a concrete detail. Describe the observable feature.

### `copy.tells` (warn)

Copy avoids stock phrases and repeated sales constructions.

Warns for English and German stock phrases of generated copy ("unlock your full potential", "in der heutigen schnelllebigen Welt"), constructions it repeats (not just … but, nicht nur … sondern) from their second use, and four or more prose em dashes above one per hundred words outside German copy. Visitors recognise these as unedited machine text. Say the concrete fact instead. copyAllow in lfm.json justifies a phrase with a reason.

### `copy.trailing-clause` (warn)

A trailing benefit clause adds a generic conclusion.

Warns when copy shows this: A trailing benefit clause adds a generic conclusion. State a specific consequence in its own sentence.

### `copy.triad` (warn)

An adjective triad adds rhythm without evidence.

Warns when copy shows this: An adjective triad adds rhythm without evidence. Keep the property that matters and explain it.

### `copy.triplets` (warn)

Sentences ending in three listed items stay rare across the site.

Warns at every occurrence when sentences and headings ending in X, Y and Z (or und) number more than ten per checked page. The repeated three-item cadence is a signature of generated copy, and lists of three abstractions say less than one concrete claim. Rewrite the repeated endings as specific facts or vary the sentence structure. Quotations, hidden copy and shared furniture are left out.

### `copy.unsourced-number` (warn)

A population percentage has no nearby attribution.

Warns when copy shows this: A population percentage has no nearby attribution. Link the study and name its date and sample.

### `copy.vague-source` (warn)

An unnamed authority makes the claim hard to verify.

Warns when copy shows this: An unnamed authority makes the claim hard to verify. Name and link the study or expert.

### `copy.wanted` (warn)

Each page holds the copy and markup the project asks for.

Warns when a page does not hold a copyRequires entry of lfm.json with severity warning the number of times it asks for. Add or remove occurrences, or change copyRequires.

## critical

### `critical.split` (warn)

The first screen paints from inlined critical CSS; the rest of the stylesheet does not block it.

Warns when lfm could not split a page's render-blocking stylesheet: laid out with only the rules its first screen needs, at 390, 768 or 1440 px wide, some element on that screen moved or painted differently, so the whole stylesheet keeps blocking the first paint. The message names the element and what changed. Usually a rule for something below the fold shapes the first screen (a grid column sized by far content, a sibling's width). Let the first screen's layout depend only on its own elements' rules.

## deck

### `deck.concept` (warn)

deliverables/deck/concept.md plans the buyer, promise, decks and look.

Warns for missing or misplaced sections, a Buyer without "Not for:", a Decks table that does not list every deck by file name with its job, a deck file the table does not plan, Look lines lfm cannot read, and Look lines a deck does not use (Paragraphs:, Line height:, Ornament:). The concept is the brief every deck is written against, and its Look sets one master for the whole set.

### `deck.config` (error)

Decks in deliverables/deck are configured in lfm.json.

Errors when deliverables/deck exists but lfm.json has no deliverables.deck, when it sells on its page without a download path of at least 16 lowercase letters, digits and single hyphens or with one a page of the site uses, when papers names a paper other than a4 and letter, or when offer names no offer in offers. The path is the only lock on the files.

### `deck.content` (warn)

The notes carry the talk, quizzes ask clearly, sample content reads as real.

Warns for lorem ipsum, John Doe and other filler, long runs of capitals, emoji, game-show brand names, the tells of generated text every deliverable's prose is read for (stock phrases, words that mark it, constructions repeated, claims of what studies show without a source), a question with more than six answers, and a translated deck whose slides differ from the first language's in count or layout. A deck with planned minutes also warns for slides without speaker notes and for notes that carry less than a fifth of its time at 130 words a minute: a deck bought to present is bought for what the presenter says.

### `deck.design` (warn)

Every slide's text fits its box and reads from the back of the room.

Warns where a slide's text needs more room than its box or a title more lines than it has, where a slide has no title, shows more than 60 words or lists more than seven points, for tables over six columns or eight rows, pictures without a description or under 144 pixels per inch on the slide (1680 pixels across for a full-width picture, sharp on a 1080p projector), less than half a minute a slide, and a slide count other than the front matter plans.

### `deck.faces` (warn)

The Look's families have every style and draw every character the decks use.

Warns when a family has no bold face, the text family has no italic, a weight and style has two files, or a slide, its title or its notes use a character the text or heading family does not draw: apps fill it in from another font, which shows.

### `deck.fonts` (error)

The Look's fonts are in deliverables/deck/fonts: static, embeddable and licensed.

Errors when a family the Look names has no regular face in deliverables/deck/fonts, a face is a variable font, cannot be read or forbids embedding, or the folder has no licence file. PowerPoint shows the faces embedded in each .pptx, Google Slides knows Google Fonts families by name, and Keynote users install the files the ZIP ships: every face is a static TrueType file of a Google Fonts family, with its OFL.txt.

### `deck.layout` (warn)

Every slide, notes page and quiz sheet prints as planned.

Warns when a slide's or notes page's text runs past its box in the print, a print has another page count or size than planned or lays out wider than its page, or text is set in a font other than the Look's, which means a character its fonts do not draw. The print places every box as the .pptx does and takes the taller of PowerPoint's line and the font's own, so a slide that fits the print fits PowerPoint, Keynote, Google Slides and LibreOffice.

### `deck.package` (error)

Every .pptx is a package PowerPoint opens without repair.

Errors when a part of a .pptx breaks the ECMA-376 schemas or Microsoft's extensions, a part has no content type, a relationship points at nothing, an id repeats, a slide names a layout the master lacks, an embedded font is unreadable, or a ZIP entry lacks the version and date PowerPoint wants. PowerPoint answers each by offering to repair the file. These are lfm's faults: report them.

### `deck.slides` (warn)

Every Google Slides master in deliverables.deck.slides is a presentation link.

Warns when an entry of deliverables.deck.slides is not the address of a Google Slides presentation (https://docs.google.com/presentation/d/…) or names no deck of the set as "<language>/<deck>". The start guide and the download page turn each into a link that makes the buyer a copy; a wrong one sends them nowhere.

### `deck.source` (error)

Every deck parses and every language has every deck planned for it.

Errors for front matter lfm cannot read or without a title, a speaking time or slide count that is none, unknown or unclosed ::: directives, rules other than a --- line between slides, headings deeper than ###, raw HTML, code blocks, images that are missing, outside images/ or not PNG or JPEG, empty slides, a second # or ## heading on a slide, columns other than two or beside more content, a picture beside more content, tables or pictures in a box or a column, a quiz inside a box or columns or two on one slide, and a language that lacks a deck the concept plans for it. A deck that does not parse ships nothing.

### `deck.theme` (error)

The Look reads well on every slide.

Errors when the ink falls below 7:1 on white or on the tint, the muted color below 4.5:1 on white, or the accent below 4.5:1 against the white the cover sets its title in. lfm sets sizes, spacing and boxes from the Look; these are the choices it cannot make.

## deliver

### `deliver.leak` (error)

No page shows where the paid files are.

Errors when a page, the sitemap or the site's page list contains a deliverable's download path: anyone could take the files without paying. Remove the link or text; buyers reach the download page from the checkout's success URL only.

### `deliver.listing` (warn)

A shop listing says what shops ask for, within their limits.

Warns when listing.md of a deliverable sold in shops is missing, out of its format, or over a shop's limits: a title over 140 characters, a description under 200 or with links or contact details, more than 13 tags or a tag over 20 characters, a price other than the page's offer, an AI use declared without its tools, a Statement line. Fix the listing; shops refuse or bury listings that break them.

### `deliver.meta` (error)

Nothing a buyer or reader reads names AI or hedges.

Errors wherever a buyer or reader meets a product's text: a book's chapters, matter, title, author, Notice: and cover; a workbook's cells, notes and rows; a printable's pages; a deck's or document's text and start guide; a paper; listing.md outside its AI section. Errors on naming AI where it is not the subject (a book's Promise, Cast or Canon, or a product about AI, makes it one), saying how the product was made, a hedge or disclaimer (not advice, consult a professional, at your own risk), saying the people are invented, and text left from drafting. In fiction a character may hedge in dialogue; the narration may not. AI use goes in listing.md's AI section as Text, Images and Tools, for the shops' own forms; no description mentions it. A disclaimer a book's subject truly needs goes in Notice:, printed on its copyright page. Delete the sentence and state what holds.

### `deliver.path` (error)

A deliverable sold on its page has an unlisted download folder.

Errors when a deliverable sells on its page (sell: page, the default) without a path, with one shorter than 16 characters or with characters other than lowercase letters, digits and single hyphens, or with one a page of the site already uses. The path is the only lock on the files buyers pay for. Use the fresh path the fix prints, and point the checkout's success URL at it.

### `deliver.seller` (warn)

Every product names its seller.

Warns while lfm.json has no seller.name for a page that sells a deliverable: the files, their start guide, the download page and the shops then name no seller. Ask the owner for the name they sell under and set "seller": {"name": "…"}.

### `deliver.shops` (warn)

The files fit every shop they are packed for.

Warns when a shop package breaks a shop's limits: a file over Etsy's 20 MB, more files than Etsy's five even after packing them by paper, links in the files that send buyers off Etsy. Make the files smaller or fewer, or sell that product elsewhere.

## design

### `design.arrows` (error)

No arrow glyphs appended to most buttons and links.

Errors when at least half of four or more buttons or links end in an arrow glyph; external-link arrows and links inside prose are excluded. Arrows on everything stop meaning direction and read as a generator habit. Keep an arrow only where it states a direction: external, next step or scroll. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.cards` (error)

No rows of three or more identical cards each led by an icon and a heading.

Errors for three or more structurally identical siblings that each start with an icon and a heading. The icon-card feature grid is the stock generated layout and flattens items of different weight into equals. Lay out by content: a lead item, a comparison table, a sequence or a list; keep equal cards for true peers. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.chrome` (error)

No repeated "A · B · C" meta strings or fake window dots.

Errors for four or more middot-separated meta strings and for fake red, yellow and green window-control dots framing a product image. Both are template chrome that adds no information. Write the information as a sentence, labelled value or list, and show the real interface without a fake frame. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.cross-page` (warn)

Pages show their own sections, not the same ones.

Warns when a content section on one page looks the same as one on another page, painted at the desktop and compared by a perceptual hash. Sections that look alike across pages read as a template filled in, and visitors stop telling the pages apart. Give each page the sections its subject needs; put what is truly shared in a component (_shared/), which is left out.

### `design.defaults` (warn)

Generator-default design signals do not pile up on one page.

Warns when four or more distinct generator-default signals appear including at least one reported finding, or five weaker ones; weak signals alone never warn on their own. Individually defensible choices add up to a page visitors recognise as generated. Decide palette, type, shape, motion and layout from the subject and remove patterns you cannot justify. Mark each deliberate one with data-reason="…"; the finding counts how many are justified.

### `design.emoji` (error)

No emoji as headings, buttons, labels or list bullets.

Errors for emoji in headings, buttons, short links, summaries, labels, legends, table headers and terms, or as list bullets. Emoji as interface decoration reads as generated and is announced verbatim by screen readers. Remove it or use a purpose-made glyph or a typographic bullet; emoji in body copy is fine. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.eyebrows` (error)

No small tracked uppercase labels restating the heading below them.

Errors for a short uppercase label, tracked or small, placed right before an h1 to h3 when it carries no information of its own (no figure, or one that repeats the heading). It restates the heading and is a generator default. Delete it or merge it into the heading; labels for time, step, price or status are fine. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.glass` (error)

No backdrop blur on three or more elements.

Errors when backdrop-filter: blur() applies to three or more elements. Reflexive glassmorphism looks generated, hurts text contrast and costs rendering time on phones. Use solid surfaces and keep blur for the one layer that truly floats over content. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.glow` (error)

No blurred decorative orbs or coloured glow shadows.

Errors for two or more heavily blurred (24 px or more) round or radial shapes, and for coloured zero-offset glows of 20 px or more on three or more elements. Floating blobs and neon glows are stock generated atmosphere and say nothing about the product. Use a real subject image, a flat field, or glow only where something emits light. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.gradient-text` (error)

No text filled with a gradient.

Errors for text painted with a gradient through background-clip: text and a transparent text fill. It is one of the most recognisable generated-page tells and often loses contrast. Carry emphasis with size, weight, position or a solid colour. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.ground` (error)

No warm off-white grounds and no paper, notebook or receipt motifs.

Errors for warm-light backgrounds (OKLCH L at least 0.88, chroma 0.004 to 0.045, hue 45 to 115 degrees) on the page ground or any visible surface of 256 px² or more; for paper, parchment, grain and noise textures (feTurbulence, such file names) and ruled lines on a ground or a layer that fills the screen; and for torn, zigzag or perforated edges: small gradient tiles repeated along one axis, diagonal hard-stop teeth or radial dots, in a background or mask. These designs repeat a recognisable generated-page signature. Use white, a cool or neutral grey, dark, or a saturated subject colour, and remove the decoration. The light scheme is checked at every viewport; data-reason does not exempt this rule.

### `design.hero` (error)

No pill badge above the hero headline, no stock centred hero.

Errors for a pill-shaped or "New"/"Introducing" badge before the first h1, and for the formula of badge, centred h1, subline and two buttons. This is the most common generated hero and tells visitors nothing specific. Lead with the product, object or action; keep a badge only for a real, dated status, as plain text. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.kit` (error)

Component-kit theme tokens are set, not left at the kit's defaults.

Errors when four or more custom properties on the root or body hold the exact default theme values of shadcn/ui (its slate and zinc HSL tokens or its OKLCH neutrals); two or three only count in design.defaults. An unthemed kit is the most recognisable generated look: the page wears the kit's identity instead of its own. Set the tokens from the concept's palette, type and form. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.machine` (error)

The page does not look generated.

Errors when the page's look shares the measurable defaults of pages site generators and language models build: an estimate from about thirty features of the page painted at the desktop and of its styles (the colours it spends and where, gradients and soft blobs, flat surfaces and empty stretches, centred heroes with two buttons, rows of identical cards, sections repeating one layout, display type, faces, corners, shadows and glass), calibrated so that about 1 % of human-made pages it never saw are flagged. Visitors recognise the generated look and discount what it sells. Change the signals it names, as the concept decides them: palette, type, form and layout from the subject. A flag is an estimate, not proof.

### `design.media` (warn)

Sections break their text with headings, lists or media.

Warns when a content section has consecutive paragraphs over 300 words with no heading, list, table, figure, quotation, details, form or media between them. Navigation, footers, templates and hidden text are not content. Long runs are hard to scan, and visitors leave them. Break the text with a subheading, a list, a table or a visual, or cut it.

### `design.mono` (error)

No monospace on eight or more labels and captions that are not code.

Errors when a monospace face sets eight or more labels or captions that are not code, data, times, tables or form controls; console-style microcopy is a generated default and is harder to read. Set labels in the text face, with tabular figures for numbers, and keep mono for code and technical values. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.motion` (error)

No scroll-reveal animation on four or more blocks.

Errors for four or more blocks with a scroll-reveal hook (data-aos, data-reveal, reveal or fade-up classes) or an animation whose first frame is invisible. Uniform fade-and-rise on every section delays content and signals a template. Spend motion on one moment tied to the concept and on feedback for interaction. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.numbering` (error)

No decorative 01, 02, 03 numbering.

Errors when three to nine labels in a row count 01, 02, 03 with a leading zero, in the text or through a decimal-leading-zero counter; tables, times, forms and code are excluded, and so is a list that reaches 10, where the zero lines the figures up. Below that the zero is pure ornament, and sections, features and benefits numbered this way claim an order they do not have. Drop the numbers; where the order matters, use an ordered list with its own 1, 2, 3. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.palette` (error)

No stock generator accent colours and no violet gradients.

Errors for Tailwind's stock indigo, violet and purple accents (v3 hex and v4 OKLCH) and Bootstrap's primary blue wherever an element computes to one (text, background, border, shadow, SVG paint), and for gradients with a violet stop whose coloured stops are all violet, blue or pink, at every viewport and in both schemes. Visitors read these palettes as generated, which makes the offer look less considered. Take colours from the product's real materials, place or brand and name each role. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.proof` (error)

No generic "trusted by" claims, placeholder faces or stock photos.

Errors for generic proof claims such as "trusted by", "as seen on" or "join 10,000+ teams" in the page's language, and for images from placeholder services (pravatar, randomuser, ui-avatars, picsum) or stock hosts (Unsplash, Pexels, Shutterstock, iStock), in an img, a source or a CSS background. Visitors recognise stand-in faces and unverifiable claims as fabricated, which undermines the real proof. Show verifiable proof next to the claim it supports, with real permitted photos, or remove it. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.sections` (error)

No assembly of four or more stock landing-page sections.

Errors when four or more stock sections appear: how it works, testimonials, pricing, FAQ, logo strip, feature grid or stat strip, their headings read in the page's language. Assembling the default section list makes the page read as a template instead of an argument for this offer. Keep a section only when it makes its own claim or does its own job for this product. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.stats` (error)

No strips of three or more big round numbers with small labels.

Errors for three or more sibling blocks showing round figures such as 10k+, 99.9 % or 50+, outside forms and tables. Unsourced vanity numbers read as filler and erode trust. Show a specific, sourced number next to the claim it proves, or remove the strip. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.stripes` (error)

No coloured left-border accent stripes on cards.

Errors when a 2 to 8 px left border is the only border on two or more boxes with a surface (background, radius, shadow or padding); quotations, list items, table cells and diffs are excluded. The side stripe is a strong generated-card fingerprint. Separate items by tone, spacing or a meaningful marker. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.surfaces` (error)

No Tailwind default soft shadow repeated across three or more boxes.

Errors when three or more boxes compute to one of Tailwind's default shadow geometries (shadow-sm to shadow-2xl). The uniform card-kit surface flattens hierarchy and reads as a template. Vary shape and elevation by role, and use shadows only for layers that float. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

### `design.type` (error)

No single stock sans for headline and body, no styled accent word.

Errors when one of the stock sans families generators default to, or the system font, sets both the h1 and the body with no heading in another face, and when one or two words inside a headline are set apart in italic and another face, or in a gradient. Both are the default typography of generated pages. Choose a display face for this subject and keep a readable text face, and set each headline in one face and colour. Deliberate? Keep it and add data-reason="why this subject needs it" on the element.

## document

### `document.concept` (warn)

deliverables/document/concept.md plans the buyer, promise, documents and look.

Warns for missing or misplaced sections, a Buyer without "Not for:", a Documents table that does not list every document by file name with its job, a document file the table does not plan, and Look lines lfm cannot read. The concept is the brief every document is written against, and its Look sets one style for the whole set.

### `document.config` (error)

Documents in deliverables/document are configured in lfm.json.

Errors when deliverables/document exists but lfm.json has no deliverables.document, when it sells on its page without a download path of at least 16 lowercase letters, digits and single hyphens or with one a page of the site uses, when papers names a paper other than a4 and letter, or when offer names no offer in offers. The path is the only lock on the files.

### `document.content` (warn)

Sample content reads as real and marks what the buyer replaces.

Warns for lorem ipsum, John Doe, Acme and other filler, long runs of capitals, emoji, the tells of generated text every deliverable's prose is read for (stock phrases, words that mark it, constructions repeated, claims of what studies show without a source), and documents without fields (==…==) for the buyer to replace. Buyers judge a template by its sample content: it should read like the real thing, with every field to change highlighted.

### `document.design` (warn)

Tables, figures and pictures keep to what reads well.

Warns for tables with more than seven columns, number columns aligned left, and pictures that print below 150 dpi at their printed width.

### `document.docs` (warn)

Every Google Docs master in deliverables.document.docs is a document link.

Warns when an entry of deliverables.document.docs is not the address of a Google Docs document (https://docs.google.com/document/d/…) or names no document of the set as "<language>/<document>". The start guide and the download page turn each into a link that makes the buyer a copy; a wrong one sends them nowhere.

### `document.faces` (warn)

The Look's families have every style and draw every character the documents use.

Warns when a family has no bold face, the text family has no italic, a weight and style has two files, or a document uses a character the text or heading family does not draw: apps fill it in from another font, which shows.

### `document.fonts` (error)

The Look's fonts are in deliverables/document/fonts: static, embeddable and licensed.

Errors when a family the Look names has no regular face in deliverables/document/fonts, a face is a variable font, cannot be read or forbids embedding, or the folder has no licence file. Word and LibreOffice show the faces embedded in each .docx, Google Docs knows Google Fonts families by name, and Pages users install the files the ZIP ships: every face is a static TrueType file of a Google Fonts family, with its OFL.txt.

### `document.layout` (warn)

Every document prints on its planned pages, paper and fonts.

Warns when a document's print runs over or under the pages its front matter plans, lands on another paper size, or sets text in a font other than the Look's, which means a character its fonts do not draw. The print follows the .docx line for line and takes the taller of the design's line and the font's own, as Word for Windows sets it, so a document that fits the print fits Word, Pages and LibreOffice.

### `document.package` (error)

Every .docx is a package Word opens without repair.

Errors when a part of a .docx breaks the ECMA-376 schemas or Microsoft's extensions, a part has no content type, a relationship points at nothing, an id repeats, or a ZIP entry lacks the version and date Word wants. Word answers each with "unreadable content" and offers to repair the file. These are lfm's faults: report them.

### `document.source` (error)

Every document parses and every language has every document.

Errors for front matter lfm cannot read or without a title, a pages count that is none, unknown or unclosed ::: directives, centered text outside ceremonial documents, headings deeper than ###, lists deeper than three levels, raw HTML, code blocks, images that are missing, outside images/ or not PNG or JPEG, a folder that is no language, two documents of one language with the same title, and a language that lacks a document the concept plans. A document that does not parse ships nothing.

### `document.theme` (error)

The Look reads well on every paper.

Errors when the ink falls below 7:1 on white or on the tint, the muted color or the accent below 4.5:1 on white, or a body line holds fewer than 45 or more than 90 characters on a paper the documents print on. lfm sets sizes, spacing and margins from the Look; these are the choices it cannot make.

## fmt

### `fmt.unformatted` (warn)

Templates and config are in the canonical form lfm fmt writes.

Warns for a template or config file that lfm fmt would change: tags not written one way (spaces inside {{ }} and {% %}, operators and filters spaced, double quotes, lowercase true, false and none), or JSON not indented two spaces a level. Files every author and agent writes the same way read and compare the same way. Run lfm fmt on the site or page; it changes only how tags and config are written, never text, HTML or white space.

## html

### `html.charset` (warn)

The page declares its encoding.

Warns when no <meta charset> (or http-equiv content-type) declares the encoding. Browsers then rely on the server's header, and guess when it has none, which garbles text saved or served elsewhere. Put <meta charset="utf-8"> first in <head>.

### `html.client-shell` (warn)

The initial HTML is readable, not an empty shell that a script fills.

Warns when a module script and an empty mount element (a <div> or <main> with an id, directly in <body>) come with at most three words and forty characters of body text and no readable <h1>. Search engines, share previews and readers without JavaScript then see nothing. The missing title, description, heading, main content and share fields this causes are folded into this finding; errors stay their own. Prerender the content and the head's metadata.

### `html.compaction` (warn)

The page ships compact: comments out, attribute quotes only where needed.

Warns when lfm's compact form of a page would have been read differently by a browser, so the page ships uncompacted instead: still correct and fully checked, only slightly larger. Compaction never touches text or white space and is proven on every page by parsing what ships, so this points at an lfm bug. Report the page to lfm.

### `html.content-model` (error)

Restricted elements sit in valid parents, and interactive elements do not nest.

Errors when list items, table parts, summary, legend, source or track sit outside their required parent, when a container holds children or text it may not, when links or buttons contain other interactive elements, forms contain forms or labels contain labels, or when block elements sit inside phrasing elements such as <span> or <button>. Browsers restructure such markup or give it no meaning, which breaks layout, clicks and screen readers. Move the element into a valid container, or make nested controls siblings.

### `html.document` (error)

One HTML5 doctype and one early UTF-8 encoding declaration.

Errors for a missing, repeated or legacy doctype, and for an encoding declaration that is not UTF-8, is repeated, or ends after the first 1,024 bytes of the page. Without the doctype browsers render in quirks mode, and a late or wrong declaration makes them guess the encoding, which garbles text. Start the page with <!doctype html> and put <meta charset="utf-8"> first in <head>.

### `html.ids` (error)

Element IDs are unique, not empty and without spaces.

Errors for duplicate IDs, and IDs that are empty or contain spaces, outside templates. Labels, ARIA references, fragment links and scripts then reach the wrong element or none. Give each element a unique ID and update the references to it.

### `html.json` (error)

Embedded JSON, JSON-LD, import maps and speculation rules are valid JSON.

Errors when an inline JSON script does not parse. Browsers, crawlers and scripts discard invalid JSON entirely, so structured data, import maps or prefetch rules silently stop working. Write strict JSON: no comments, no trailing commas.

### `html.reason` (error)

Each data-reason says why, in words.

Errors when a data-reason holds no reason: fewer than three words, an ellipsis, or a marker of unfinished work. data-reason exempts an element from the copy and design rules, so the reason is the record of a deliberate choice; cite the research ID or the concept section that calls for it.

### `html.references` (error)

ID references in labels, forms, ARIA and popovers point at existing elements.

Errors when for, form, list, headers, popovertarget, commandfor or an aria-* reference names an ID no element on the page has. A dangling reference leaves a field unlabelled or a control unwired. Add the target element or fix the reference; a target created by script cannot be verified.

### `html.syntax` (error)

The page parses as written, without the browser repairing it.

Errors when the HTML a page ships is malformed, so browsers repair it into another tree than the one lfm built and checked: unclosed or misnested elements, stray end tags, elements where they cannot be. Visitors would get a page nobody checked. Fix the markup at the line given.

## icons

### `icons.small` (warn)

The icon source is large enough for app icons.

Warns when a page's raster icon is smaller than 512 pixels on a side: the app icons lfm makes from it (Android, iOS, the manifest) will be blurry. Use an SVG icon, or a PNG of at least 512 by 512.

## images

### `images.cmyk` (warn)

Photos are in sRGB.

Warns for a CMYK JPEG: browsers and lfm's encoder convert its colours only approximately, so it may look off on screen. Export it as an sRGB JPEG.

### `images.generated` (error)

A generated image stands only where the concept plans one, never for a person, the product or a place.

Errors when an image's own metadata says it was generated (a C2PA manifest or the IPTC digital source type naming trainedAlgorithmicMedia or compositeWithTrainedAlgorithmicMedia, or a generator's signature: Stable Diffusion's parameters, a Software tag naming a generator) and the page's concept.md plans no generated image, its Imagery row says photo, or its alternative text or caption says it shows a person, the product or a place. Buyers take such a picture as evidence. Photograph what must be real, or change the image's row to generated with a job that only illustrates. data-reason cannot excuse it.

### `images.sizes` (warn)

A fluid image says how wide it shows.

Warns for an <img> with responsive candidates but neither width nor sizes: browsers then assume it fills the screen and load a larger file than it shows, on phones most of all. Add sizes with its displayed width, or a width attribute.

## intensity

### `intensity.ceiling` (error)

A restrained page stays lean: one moment of motion at most.

Errors when a restrained page runs more than one moment of motion: animations on load, what moves as the visitor scrolls, script animations, autoplaying video. Restrained is a promise of calm and speed, and motion beyond one orchestrated moment breaks it. Keep the moment the concept names and feedback on input, or raise the intensity in lfm.json for a reason the concept cites.

### `intensity.first-screen` (error)

The first screen holds the media its intensity asks for.

Errors when the first screen at the phone or the desktop shows less media than the level asks: 30 % of the screen at balanced, half the screen at immersive, where it must also move or respond. The first screen decides whether a visitor stays; lfm measures what shows there, icons excluded. Show the product, the place or the work at the size the level promises.

### `intensity.page` (error)

The page's motion, interaction, media and layout match its intensity.

Errors at balanced when fewer than half the content sections hold media, when the page has fewer than two or more than four moments of motion, when nothing beyond a form responds to input, or when three sections in a row share a layout; at immersive when two in a row share one. Counted from the built page at the phone and the desktop. Give the sections their own layouts and the moments and interactions the concept plans, or set the level the page is.

### `intensity.section` (error)

Each content section brings what the page's intensity asks of it.

Errors when a content section lacks a register its level requires: at balanced, two beyond text (media, motion, interaction, display type, its own composition, colour or depth, detail); at immersive, media over a fifth of it, a moment of motion and something that responds to input, and three of the other four. A moment or interaction the concept's Spine plans for the section and the page does not have is named too. The level is the promise of the page (lfm.json "intensity"): build what the section plans, or lower the level for a reason the concept cites.

## jsonld

### `jsonld.block` (error)

Structured data comes from one JSON-LD block, made from config.

Errors for a handwritten <script type="application/ld+json"> in a template and for more than one JSON-LD block on a page. Scattered blocks drift from the config and contradict each other in search results. Declare structured data under jsonld in lfm.json (its strings are templates), using @graph for several entities, and delete the handwritten scripts.

### `jsonld.context` (warn)

The JSON-LD block uses contexts and features lfm can verify offline.

Warns when the block uses a remote @context other than Schema.org's, which lfm bundles, or a JSON-LD feature its offline expansion does not cover (scoped contexts, @reverse, @nest, @included, language and index maps). Builds never fetch contexts, so nothing was verified. Use https://schema.org and plain properties, or inline the context.

### `jsonld.dropped` (warn)

Every JSON-LD property is defined, and the block holds node data.

Warns for properties no @context or @vocab defines, which JSON-LD processors drop, and for a block that expands to nothing. Search engines never see those facts. Set "@context": "https://schema.org" and check each property's spelling.

### `jsonld.empty` (warn)

A jsonld value selects content, not null or an empty string.

Warns when a string of jsonld in lfm.json is exactly one value, and that value is null or empty. Search engines read an empty name or price as missing data, or as a mistake. Point the template at the field that holds the content, or remove the property.

### `jsonld.faq` (warn)

FAQ questions and answers in the JSON-LD are visible on the page.

Warns when a FAQPage question or its accepted answer does not appear in the page's visible text. Search engines expect marked-up answers to be there for readers, and drop or penalise those that are not. Render the same questions and answers in both places.

### `jsonld.graph` (warn)

The page's and publisher's identities, references and dates agree.

Warns for more than one Organization, WebSite or WebPage, an inline publisher, seller, provider or brand owner that should be a reference, a reference to another Organization, invalid or reversed datePublished and dateModified, and a WebPage whose @id is not the canonical URL, whose isPartOf misses the WebSite or whose inLanguage differs from the page's. Conflicting descriptions blur which entity stands behind the page. Describe each entity once with an @id and reference it.

### `jsonld.identity` (warn)

Organization identities agree, and references resolve.

Warns when one Organization @id is described with different name, url, logo or sameAs, when a publisher, seller, provider or author references an @id the page does not define, and when an inline publisher has no name. Conflicting identities can attach the page to the wrong entity. Define each referenced node on the page and keep its fields the same.

### `jsonld.structure` (error)

The JSON-LD block is valid JSON-LD.

Errors when the block is not an object or array, exceeds depth 128 or 100,000 values, or breaks JSON-LD's rules: an @id or @type that is not a string, a value object with other keys, a context that redefines a keyword. Search engines ignore structured data they cannot process, so rich results and assistant answers lose these facts. Fix the reported keyword or nesting in jsonld in lfm.json; valid JSON can still be invalid JSON-LD.

## layout

### `layout.broken-words` (warn)

Words break at a hyphen, or not at all.

Warns when, laid out at 390, 768 or 1440 px wide, a line breaks inside a word without a hyphen, as overflow-wrap: anywhere or word-break: break-all do to a word too long for its box: Versicherungs | vergleich reads as two words, and browsers draw it so. Let it hyphenate: hyphens: auto with the page's lang breaks at a syllable and draws the hyphen (lfm hyphenates as browsers do, so such breaks are not reported). Or give the word room: a wider box, a shorter word, a smaller size at that width.

### `layout.contrast` (warn)

Text reaches the WCAG contrast minimum on the ground it really stands on.

Warns for legible text below 4.5:1 against its ground (3:1 from 24 px, or 18.7 px bold), at any screen size in light and dark. The ground is what paints under the text: flat colours composed in paint order on the page's canvas, or, over an image, gradient, video or filter, the painted pixels with the text left out, judged by their worst tenth. Low contrast loses readers in sunlight, on cheap screens and with weak eyes. Darken or lighten the text or its ground, or give text over an image its own scrim.

### `layout.covered` (warn)

No pinned layer covers text in every frame that shows it.

Warns when, scrolling the page half a screen at a time at 390, 768 or 1440 px wide, a fixed or sticky layer at least a fifth of the screen tall paints over text (with its own background or media, at half opacity or more) in every position where the text is on screen, so it can never be read. Text that only passes under a header while scrolling is fine. Give the text a zone the pinned layer never overlaps at that size, shrink or unpin the layer, or let the text scroll above it.

### `layout.empty` (warn)

Every frame of the page shows legible text or an image.

Warns when, scrolling half a screen at a time at 390, 768 or 1440 px wide, a stretch of the page shows no legible text, image or large background (at half opacity or more, outside fixed bars and thin sticky headers), or only faded content. Visitors stop scrolling where nothing seems to come. A page whose scripts change it or respond to scrolling is judged as they leave each frame: scrolled half a screen at a time, with a second at each position for what scrolling reveals. Tighten the spacing, keep each item legible until the next arrives, fade whole units, keep a cue inside pinned parts.

### `layout.first-screen` (warn)

The first screen shows the main heading and a way to act, at every screen size.

Warns when, before any scrolling at 390, 768 or 1440 px wide, no h1 is legible (on screen, more than 2 px in each direction, at 50 % opacity or more), or no link, button, field or summary is. Visitors decide on the first screen whether the page is for them and what to do; one that shows neither what the page offers nor a way to act loses them. Let the h1 and the first action appear, readable, before any scrolling.

### `layout.glyphs` (warn)

Every character is drawn in the font its element names.

Warns when text uses characters its first font-family (one the page or printable ships a font file for with @font-face; local() fonts are the visitor's own) has no glyph for at the weight and style in use, such as umlauts, quotes, currency signs or arrows outside a subset or its unicode-range. Browsers and the printer then draw those characters in the next font of the list or a system font: letters of another shape and weight in the middle of a word. Use a font file or subset that covers the characters, widen the face's unicode-range, or set the characters in a face that has them.

### `layout.no-script` (warn)

Without JavaScript the page shows its main heading and most of its words.

Warns when, at 390×844, the first screen without JavaScript shows no legible main heading while the page with its scripts run does, or when it shows fewer than half the words the scripted page shows (from 40 words). Finished CSS animations count in both. Readers whose script fails, crawlers that do not run scripts and assistants that read the HTML see only the first version. Put the heading, the offer and the explanations in the HTML; let scripts compute and enhance.

### `layout.overflow` (warn)

The page never scrolls sideways, at any screen size.

Warns when, laid out at 390, 768 or 1440 px wide, an element reaches past the right edge of the screen, so the page scrolls sideways; it names the widest elements. Content inside an element that clips or scrolls (overflow other than visible) and fixed layers do not count, as in browsers. A page that scrolls sideways on a phone feels broken and hides its edge. Let the named element wrap, shrink or scroll inside itself.

### `layout.small-text` (warn)

Text renders at 9 px or more.

Warns for legible text (at least two characters, on a box larger than 2 px, at 50 % opacity or more) whose font size renders under 9 CSS px at any screen size, SVG text scaled with its drawing included. Nobody reads it without zooming. Set text at 9 px or more where it renders; small print reads well from 12 px.

### `layout.split` (warn)

A number stays on one line with its unit, a short compound with its hyphen.

Warns when, laid out at 390, 768 or 1440 px wide, a line breaks between a number and its unit or currency (49 | €, 3 | kg, 20 | %) or inside a short compound at its hyphen (E- | Mail). The two halves read as two values. Put a no-break space (&nbsp;) or a non-breaking hyphen (U+2011) inside it, or white-space: nowrap on it.

## lfm

### `lfm.init` (error)

lfm init creates the page or site it is asked for.

Errors when lfm init cannot create what it was asked for: the folder already holds a page or site, it is inside another page, or the files cannot be written. Nothing was changed. Choose another folder, or fix the permissions the message names.

### `lfm.internal` (error)

lfm runs without failing itself.

Errors when lfm itself fails: an unexpected exception that is a bug in lfm, reported instead of a crash, with where it happened. The command did not finish. Report it to lfm with the message and the files involved.

### `lfm.usage` (error)

The command line is one lfm understands.

Errors for a command line lfm cannot understand: an unknown command or flag, a missing or extra argument, a value of the wrong kind. Nothing was done. Fix the command as the message suggests; lfm <command> --help shows its usage.

## lighthouse

### `lighthouse.accesskeys` (warn)

[accesskey] values are unique.

Warns when Lighthouse's accesskeys audit (accessibility) would fail on the page: [accesskey] values are unique is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give each accesskey a value of its own.

### `lighthouse.aria-allowed-attr` (warn)

[aria-*] attributes match their roles.

Warns when Lighthouse's aria-allowed-attr audit (accessibility) would fail on the page: [aria-*] attributes match their roles is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Remove the ARIA attributes the element's role does not support.

### `lighthouse.aria-command-name` (warn)

button, link, and menuitem elements have accessible names.

Warns when Lighthouse's aria-command-name audit (accessibility) would fail on the page: button, link, and menuitem elements have accessible names is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Name each command: visible text, aria-label or aria-labelledby.

### `lighthouse.aria-conditional-attr` (warn)

ARIA attributes are used as specified for the element's role.

Warns when Lighthouse's aria-conditional-attr audit (accessibility) would fail on the page: aRIA attributes are used as specified for the element's role is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Keep aria-checked off native checkboxes and radios (their checked state is the truth).

### `lighthouse.aria-deprecated-role` (warn)

Deprecated ARIA roles were not used.

Warns when Lighthouse's aria-deprecated-role audit (accessibility) would fail on the page: deprecated ARIA roles were not used is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Use a current role.

### `lighthouse.aria-dialog-name` (warn)

Elements with role="dialog" or role="alertdialog" have accessible names.

Warns when Lighthouse's aria-dialog-name audit (accessibility) would fail on the page: elements with role="dialog" or role="alertdialog" have accessible names is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Name the dialog with aria-label or aria-labelledby.

### `lighthouse.aria-hidden-body` (warn)

[aria-hidden="true"] is not present on the document <body>.

Warns when Lighthouse's aria-hidden-body audit (accessibility) would fail on the page: [aria-hidden="true"] is not present on the document <body> is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Remove aria-hidden from <body>.

### `lighthouse.aria-hidden-focus` (warn)

[aria-hidden="true"] elements do not contain focusable descendents.

Warns when Lighthouse's aria-hidden-focus audit (accessibility) would fail on the page: [aria-hidden="true"] elements do not contain focusable descendents is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Take hidden content out of the tab order (tabindex=-1, inert) or stop hiding it.

### `lighthouse.aria-input-field-name` (warn)

ARIA input fields have accessible names.

Warns when Lighthouse's aria-input-field-name audit (accessibility) would fail on the page: aRIA input fields have accessible names is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Name each custom field: aria-label or aria-labelledby.

### `lighthouse.aria-meter-name` (warn)

ARIA meter elements have accessible names.

Warns when Lighthouse's aria-meter-name audit (accessibility) would fail on the page: aRIA meter elements have accessible names is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Name the meter.

### `lighthouse.aria-progressbar-name` (warn)

ARIA progressbar elements have accessible names.

Warns when Lighthouse's aria-progressbar-name audit (accessibility) would fail on the page: aRIA progressbar elements have accessible names is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Name the progress bar.

### `lighthouse.aria-prohibited-attr` (warn)

Elements use only permitted ARIA attributes.

Warns when Lighthouse's aria-prohibited-attr audit (accessibility) would fail on the page: elements use only permitted ARIA attributes is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Remove aria-label and aria-labelledby where the role takes no name (a <div> or <span> without a role); name the content instead.

### `lighthouse.aria-required-attr` (warn)

[role]s have all required [aria-*] attributes.

Warns when Lighthouse's aria-required-attr audit (accessibility) would fail on the page: [role]s have all required [aria-*] attributes is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Add the attributes the role requires.

### `lighthouse.aria-required-children` (warn)

Elements with an ARIA [role] that require children to contain a specific [role] have all required children.

Warns when Lighthouse's aria-required-children audit (accessibility) would fail on the page: elements with an ARIA [role] that require children to contain a specific [role] have all required children is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give the role its required children (a list its listitems, a tablist its tabs).

### `lighthouse.aria-required-parent` (warn)

[role]s are contained by their required parent element.

Warns when Lighthouse's aria-required-parent audit (accessibility) would fail on the page: [role]s are contained by their required parent element is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Put the element inside its required parent role (a listitem in a list, a tab in a tablist).

### `lighthouse.aria-roles` (warn)

[role] values are valid.

Warns when Lighthouse's aria-roles audit (accessibility) would fail on the page: [role] values are valid is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Use a valid, non-abstract ARIA role.

### `lighthouse.aria-text` (warn)

Elements with the role=text attribute do not have focusable descendents.

Warns when Lighthouse's aria-text audit (accessibility) would fail on the page: elements with the role=text attribute do not have focusable descendents is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Keep focusable elements out of role=text.

### `lighthouse.aria-toggle-field-name` (warn)

ARIA toggle fields have accessible names.

Warns when Lighthouse's aria-toggle-field-name audit (accessibility) would fail on the page: aRIA toggle fields have accessible names is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Name each custom toggle.

### `lighthouse.aria-tooltip-name` (warn)

ARIA tooltip elements have accessible names.

Warns when Lighthouse's aria-tooltip-name audit (accessibility) would fail on the page: aRIA tooltip elements have accessible names is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Name the tooltip.

### `lighthouse.aria-treeitem-name` (warn)

ARIA treeitem elements have accessible names.

Warns when Lighthouse's aria-treeitem-name audit (accessibility) would fail on the page: aRIA treeitem elements have accessible names is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Name the tree item.

### `lighthouse.aria-valid-attr` (warn)

[aria-*] attributes are valid and not misspelled.

Warns when Lighthouse's aria-valid-attr audit (accessibility) would fail on the page: [aria-*] attributes are valid and not misspelled is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Correct the ARIA attribute's name.

### `lighthouse.aria-valid-attr-value` (warn)

[aria-*] attributes have valid values.

Warns when Lighthouse's aria-valid-attr-value audit (accessibility) would fail on the page: [aria-*] attributes have valid values is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give each ARIA attribute a value its type allows.

### `lighthouse.autocomplete-valid` (warn)

[autocomplete] attributes are used correctly.

Warns when Lighthouse's autocomplete-valid audit (accessibility) would fail on the page: [autocomplete] attributes are used correctly is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Use autocomplete tokens from the HTML standard.

### `lighthouse.button-name` (warn)

Buttons have an accessible name.

Warns when Lighthouse's button-name audit (accessibility) would fail on the page: buttons have an accessible name is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give each button visible text or an aria-label.

### `lighthouse.bypass` (warn)

The page contains a heading, skip link, or landmark region.

Warns when Lighthouse's bypass audit (accessibility) would fail on the page: the page contains a heading, skip link, or landmark region is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give the page a <main>, a heading or a skip link.

### `lighthouse.canonical` (warn)

Document has a valid rel=canonical.

Warns when Lighthouse's canonical audit (SEO) would fail on the page: document has a valid rel=canonical is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the SEO score the report shows. Point the canonical at the page's own absolute URL.

### `lighthouse.charset` (warn)

Properly defines charset.

Warns when Lighthouse's charset audit (best practices) would fail on the page: properly defines charset is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the best-practices score the report shows. Declare <meta charset="utf-8"> in the first 1024 bytes.

### `lighthouse.color-contrast` (warn)

Background and foreground colors have a sufficient contrast ratio.

Warns when Lighthouse's color-contrast audit (accessibility) would fail on the page: background and foreground colors have a sufficient contrast ratio is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Raise the text's contrast against its ground to 4.5:1 (3:1 for large text).

### `lighthouse.crawlable-anchors` (warn)

Links are crawlable.

Warns when Lighthouse's crawlable-anchors audit (SEO) would fail on the page: links are crawlable is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the SEO score the report shows. Give links a real href.

### `lighthouse.cumulative-layout-shift` (warn)

CLS is in Lighthouse's good range on its mobile settings.

Warns when the page's CLS, simulated as Lighthouse simulates it (Lantern, slow 4G and a 4x slower CPU) on the load lfm knows, is above 0.1: Lighthouse scores it under 0.9 and it weighs 25 of the performance score. Give every image and embed a width and height (or an aspect-ratio), and let scripts add content below the first screen or in reserved space, never above what is already shown.

### `lighthouse.definition-list` (warn)

<dl>'s contain only properly-ordered <dt> and <dd> groups, <script>, <template> or <div> elements.

Warns when Lighthouse's definition-list audit (accessibility) would fail on the page: <dl>'s contain only properly-ordered <dt> and <dd> groups, <script>, <template> or <div> elements is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Keep only <dt>, <dd> and wrapping <div>s directly inside <dl>.

### `lighthouse.deprecations` (warn)

Avoids deprecated APIs.

Warns when Lighthouse's deprecations audit (best practices) would fail on the page: avoids deprecated APIs is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the best-practices score the report shows. Replace the deprecated feature as the finding says.

### `lighthouse.dlitem` (warn)

Definition list items are wrapped in <dl> elements.

Warns when Lighthouse's dlitem audit (accessibility) would fail on the page: definition list items are wrapped in <dl> elements is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Put <dt> and <dd> inside a <dl>.

### `lighthouse.doctype` (warn)

Page has the HTML doctype.

Warns when Lighthouse's doctype audit (best practices) would fail on the page: page has the HTML doctype is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the best-practices score the report shows. Start the page with <!doctype html>.

### `lighthouse.document-title` (warn)

Document has a <title> element.

Warns when Lighthouse's document-title audit (accessibility) would fail on the page: document has a <title> element is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give the page a <title>.

### `lighthouse.duplicate-id-aria` (warn)

ARIA IDs are unique.

Warns when Lighthouse's duplicate-id-aria audit (accessibility) would fail on the page: aRIA IDs are unique is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give each id an ARIA attribute or label points at a value of its own.

### `lighthouse.errors-in-console` (warn)

No browser errors logged to the console.

Warns when Lighthouse's errors-in-console audit (best practices) would fail on the page: no browser errors logged to the console is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the best-practices score the report shows. Fix the errors scripts and requests hit on load.

### `lighthouse.first-contentful-paint` (warn)

FCP is in Lighthouse's good range on its mobile settings.

Warns when the page's FCP, simulated as Lighthouse simulates it (Lantern, slow 4G and a 4x slower CPU) on the load lfm knows, is above 1.8 s: Lighthouse scores it under 0.9 and it weighs 10 of the performance score. Make the first screen's path short: fewer and smaller render-blocking stylesheets and scripts (critical CSS inline, the rest deferred), and a lighter HTML document.

### `lighthouse.form-field-multiple-labels` (warn)

No form fields have multiple labels.

Warns when Lighthouse's form-field-multiple-labels audit (accessibility) would fail on the page: no form fields have multiple labels is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Keep one <label> per field.

### `lighthouse.frame-title` (warn)

<frame> or <iframe> elements have a title.

Warns when Lighthouse's frame-title audit (accessibility) would fail on the page: <frame> or <iframe> elements have a title is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give each iframe a title.

### `lighthouse.geolocation-on-start` (warn)

Avoids requesting the geolocation permission on page load.

Warns when Lighthouse's geolocation-on-start audit (best practices) would fail on the page: avoids requesting the geolocation permission on page load is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the best-practices score the report shows. Ask for location only on a visitor's action.

### `lighthouse.heading-order` (warn)

Heading elements appear in a sequentially-descending order.

Warns when Lighthouse's heading-order audit (accessibility) would fail on the page: heading elements appear in a sequentially-descending order is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Step heading levels down by one at a time.

### `lighthouse.hreflang` (warn)

Document has a valid hreflang.

Warns when Lighthouse's hreflang audit (SEO) would fail on the page: document has a valid hreflang is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the SEO score the report shows. Use valid language codes (or x-default) in hreflang.

### `lighthouse.html-has-lang` (warn)

<html> element has a [lang] attribute.

Warns when Lighthouse's html-has-lang audit (accessibility) would fail on the page: <html> element has a [lang] attribute is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Set lang on <html>.

### `lighthouse.html-lang-valid` (warn)

<html> element has a valid value for its [lang] attribute.

Warns when Lighthouse's html-lang-valid audit (accessibility) would fail on the page: <html> element has a valid value for its [lang] attribute is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Use a valid language tag (en, de-DE).

### `lighthouse.html-xml-lang-mismatch` (warn)

<html> element has an [xml:lang] attribute with the same base language as the [lang] attribute.

Warns when Lighthouse's html-xml-lang-mismatch audit (accessibility) would fail on the page: <html> element has an [xml:lang] attribute with the same base language as the [lang] attribute is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Let xml:lang and lang name the same language.

### `lighthouse.http-status-code` (warn)

Page has successful HTTP status code.

Warns when Lighthouse's http-status-code audit (SEO) would fail on the page: page has successful HTTP status code is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the SEO score the report shows. Serve the page with 200.

### `lighthouse.image-alt` (warn)

Image elements have [alt] attributes.

Warns when Lighthouse's image-alt audit (accessibility) would fail on the page: image elements have [alt] attributes is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give each informative image an alt; a decorative one alt="".

### `lighthouse.image-aspect-ratio` (warn)

Displays images with correct aspect ratio.

Warns when Lighthouse's image-aspect-ratio audit (best practices) would fail on the page: displays images with correct aspect ratio is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the best-practices score the report shows. Show images at their own aspect ratio, or crop with object-fit.

### `lighthouse.image-size-responsive` (warn)

Serves images with appropriate resolution.

Warns when Lighthouse's image-size-responsive audit (best practices) would fail on the page: serves images with appropriate resolution is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the best-practices score the report shows. Serve images at their displayed size times the screen's pixel ratio.

### `lighthouse.input-button-name` (warn)

Input buttons have discernible text.

Warns when Lighthouse's input-button-name audit (accessibility) would fail on the page: input buttons have discernible text is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give the button a value.

### `lighthouse.input-image-alt` (warn)

<input type="image"> elements have [alt] text.

Warns when Lighthouse's input-image-alt audit (accessibility) would fail on the page: <input type="image"> elements have [alt] text is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give the image input an alt.

### `lighthouse.inspector-issues` (warn)

No issues in the Issues panel in Chrome Devtools.

Warns when Lighthouse's inspector-issues audit (best practices) would fail on the page: no issues in the Issues panel in Chrome Devtools is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the best-practices score the report shows. Fix what the finding names: mixed content, a Content Security Policy that blocks the page's own code, cookies Chrome flags, files a cross-origin policy blocks.

### `lighthouse.is-crawlable` (warn)

Page isn't blocked from indexing.

Warns when Lighthouse's is-crawlable audit (SEO) would fail on the page: page isn't blocked from indexing is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the SEO score the report shows. Remove noindex where the page should be found.

### `lighthouse.is-on-https` (warn)

Uses HTTPS.

Warns when Lighthouse's is-on-https audit (best practices) would fail on the page: uses HTTPS is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the best-practices score the report shows. Serve the page and every file it loads over HTTPS.

### `lighthouse.label` (warn)

Form elements have associated labels.

Warns when Lighthouse's label audit (accessibility) would fail on the page: form elements have associated labels is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give each field a <label> (or aria-label).

### `lighthouse.landmark-one-main` (warn)

Document has a main landmark.

Warns when Lighthouse's landmark-one-main audit (accessibility) would fail on the page: document has a main landmark. is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Wrap the main content in <main>.

### `lighthouse.largest-contentful-paint` (warn)

LCP is in Lighthouse's good range on its mobile settings.

Warns when the page's LCP, simulated as Lighthouse simulates it (Lantern, slow 4G and a 4x slower CPU) on the load lfm knows, is above 2.5 s: Lighthouse scores it under 0.9 and it weighs 25 of the performance score. Let the largest first-screen element arrive early: a smaller hero image in a modern format at its displayed size, preloaded or with fetchpriority=high, never lazy; web fonts the headline waits for preloaded or swapped.

### `lighthouse.link-in-text-block` (warn)

Links are distinguishable without relying on color.

Warns when Lighthouse's link-in-text-block audit (accessibility) would fail on the page: links are distinguishable without relying on color is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Underline links in running text, or set them 3:1 apart from the text around them.

### `lighthouse.link-name` (warn)

Links have a discernible name.

Warns when Lighthouse's link-name audit (accessibility) would fail on the page: links have a discernible name is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give each link text, or an aria-label.

### `lighthouse.link-text` (warn)

Links have descriptive text.

Warns when Lighthouse's link-text audit (SEO) would fail on the page: links have descriptive text is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the SEO score the report shows. Say where each link leads instead of "click here" or "more".

### `lighthouse.list` (warn)

Lists contain only <li> elements and script supporting elements (<script> and <template>).

Warns when Lighthouse's list audit (accessibility) would fail on the page: lists contain only <li> elements and script supporting elements (<script> and <template>). is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Keep only <li> directly inside <ul> and <ol>.

### `lighthouse.listitem` (warn)

List items (<li>) are contained within <ul>, <ol> or <menu> parent elements.

Warns when Lighthouse's listitem audit (accessibility) would fail on the page: list items (<li>) are contained within <ul>, <ol> or <menu> parent elements is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Put <li> inside <ul>, <ol> or <menu>.

### `lighthouse.meta-description` (warn)

Document has a meta description.

Warns when Lighthouse's meta-description audit (SEO) would fail on the page: document has a meta description is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the SEO score the report shows. Write a meta description.

### `lighthouse.meta-refresh` (warn)

The document does not use <meta http-equiv="refresh">.

Warns when Lighthouse's meta-refresh audit (accessibility) would fail on the page: the document does not use <meta http-equiv="refresh"> is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Remove the timed refresh.

### `lighthouse.meta-viewport` (warn)

[user-scalable="no"] is not used in the <meta name="viewport"> element and the [maximum-scale] attribute is not less than 5.

Warns when Lighthouse's meta-viewport audit (accessibility) would fail on the page: [user-scalable="no"] is not used in the <meta name="viewport"> element and the [maximum-scale] attribute is not less than 5. is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Let visitors zoom: drop user-scalable=no and maximum-scale under 5.

### `lighthouse.notification-on-start` (warn)

Avoids requesting the notification permission on page load.

Warns when Lighthouse's notification-on-start audit (best practices) would fail on the page: avoids requesting the notification permission on page load is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the best-practices score the report shows. Ask for notifications only on a visitor's action.

### `lighthouse.object-alt` (warn)

<object> elements have alternate text.

Warns when Lighthouse's object-alt audit (accessibility) would fail on the page: <object> elements have alternate text is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Name the object (aria-label or title).

### `lighthouse.paste-preventing-inputs` (warn)

Allows users to paste into input fields.

Warns when Lighthouse's paste-preventing-inputs audit (best practices) would fail on the page: allows users to paste into input fields is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the best-practices score the report shows. Let fields accept pasting.

### `lighthouse.presentation-role-conflict` (warn)

Elements with role="presentation" or role="none" are not focusable and have no global ARIA attributes.

Warns when Lighthouse's presentation-role-conflict audit (accessibility) would fail on the page: elements with role="presentation" or role="none" are not focusable and have no global ARIA attributes is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Drop the presentational role, or the focusability and ARIA attributes.

### `lighthouse.redirects-http` (warn)

Redirects HTTP traffic to HTTPS.

Warns when Lighthouse's redirects-http audit (best practices) would fail on the page: redirects HTTP traffic to HTTPS is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the best-practices score the report shows. Let the host redirect HTTP to HTTPS.

### `lighthouse.robots-txt` (warn)

robots.txt is valid.

Warns when Lighthouse's robots-txt audit (SEO) would fail on the page: robots.txt is valid is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the SEO score the report shows. Fix the lines of robots.txt the finding names.

### `lighthouse.select-name` (warn)

Select elements have associated label elements.

Warns when Lighthouse's select-name audit (accessibility) would fail on the page: select elements have associated label elements is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Give the select a <label>.

### `lighthouse.skip-link` (warn)

Skip links are focusable.

Warns when Lighthouse's skip-link audit (accessibility) would fail on the page: skip links are focusable is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Point each skip link at an element that exists.

### `lighthouse.speed-index` (warn)

SI is in Lighthouse's good range on its mobile settings.

Warns when the page's SI, simulated as Lighthouse simulates it (Lantern, slow 4G and a 4x slower CPU) on the load lfm knows, is above 3.4 s: Lighthouse scores it under 0.9 and it weighs 10 of the performance score. Show the first screen sooner and all at once: the same as for the first paint, with its images and fonts early.

### `lighthouse.svg-img-alt` (warn)

Elements with an img role have an alternative text.

Warns when Lighthouse's svg-img-alt audit (accessibility) would fail on the page: elements with an img role have an alternative text is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Name the SVG (a <title> or aria-label).

### `lighthouse.tabindex` (warn)

No element has a [tabindex] value greater than 0.

Warns when Lighthouse's tabindex audit (accessibility) would fail on the page: no element has a [tabindex] value greater than 0 is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Use tabindex 0 or -1, never above.

### `lighthouse.target-size` (warn)

Touch targets have sufficient size and spacing.

Warns when Lighthouse's target-size audit (accessibility) would fail on the page: touch targets have sufficient size and spacing is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Make touch targets 24 px or more, or space them 24 px apart.

### `lighthouse.td-headers-attr` (warn)

Cells in a <table> element that use the [headers] attribute refer to table cells within the same table.

Warns when Lighthouse's td-headers-attr audit (accessibility) would fail on the page: cells in a <table> element that use the [headers] attribute refer to table cells within the same table. is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Point headers at <th> ids in the same table.

### `lighthouse.th-has-data-cells` (warn)

<th> elements and elements with [role="columnheader"/"rowheader"] have data cells they describe.

Warns when Lighthouse's th-has-data-cells audit (accessibility) would fail on the page: <th> elements and elements with [role="columnheader"/"rowheader"] have data cells they describe. is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Remove headers without data, or give them data cells.

### `lighthouse.third-party-cookies` (warn)

Avoids third-party cookies.

Warns when Lighthouse's third-party-cookies audit (best practices) would fail on the page: avoids third-party cookies is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the best-practices score the report shows. Drop what sets cookies from another site, or load it only after the visitor's consent.

### `lighthouse.total-blocking-time` (warn)

TBT is in Lighthouse's good range on its mobile settings.

Warns when the page's TBT, simulated as Lighthouse simulates it (Lantern, slow 4G and a 4x slower CPU) on the load lfm knows, is above 0.2 s: Lighthouse scores it under 0.9 and it weighs 30 of the performance score. Split long script work into short tasks, defer what the first screen does not need, and stop loops that run on every frame without need.

### `lighthouse.valid-lang` (warn)

[lang] attributes have a valid value.

Warns when Lighthouse's valid-lang audit (accessibility) would fail on the page: [lang] attributes have a valid value is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Use valid language tags.

### `lighthouse.video-caption` (warn)

<video> elements contain a <track> element with [kind="captions"].

Warns when Lighthouse's video-caption audit (accessibility) would fail on the page: <video> elements contain a <track> element with [kind="captions"] is not met. lfm answers it from the page's markup, styles, layout and scripts, and for a page lfm check fetched from how it was served, as Lighthouse 13 judges it, and counts it into the accessibility score the report shows. Add a captions track.

## links

### `links.behavior` (warn)

Links are crawlable, resources are HTTPS, and download links can work.

Warns for navigation that relies on a click handler or role=link instead of an href, javascript: or bare # links, href on elements that are not links, HTTP resources on an HTTPS page, and download links to another origin. Crawlers and keyboard users cannot follow handler-only links, browsers block mixed content, and they ignore download on another origin. Use <a href> for navigation and <button> for actions, serve resources over HTTPS, and offer downloads from the page's own origin.

### `links.declared` (error)

External links come from the config.

Errors for an external URL written into a template or visible copy instead of printed from lfm.json or lfm-root.json. A URL in the config is checked once and changed in one place; one typed into a page is easily invented or stale. Put the URL in the config and print it from there.

### `links.form` (error)

Links to pages use the site's trailing-slash form.

Errors for a link to a page written in the other form than the site's trailingSlash setting (/about against /about/). The other form answers with a redirect or a second copy of the page. Write the link in the form the message gives.

### `links.fragments` (error)

A link to #id finds that id on its page.

Errors for a link whose fragment names an id the target page does not have, so the browser lands at the top instead of the section. Add the id to the target element, or fix the fragment.

### `links.orphan` (warn)

Every page is linked from another page.

Warns, when a whole site compiles, for a page no other page links to. Visitors and search engines find it only by its address. Link to it from a related page or the navigation, or remove it.

### `links.relative` (error)

Links to pages are root paths.

Errors for a relative link to a page (../pricing/). It breaks when the page that holds it moves, and in shared components it leads somewhere else on every page. Write the root path the message gives.

### `links.syntax` (error)

Every link can work as written.

Errors for a link that cannot work as written: an empty href, or a protocol-relative URL (//host/path), whose scheme depends on the page it is on. Give the link its target, as a root path for a page or a full https:// URL from the config.

### `links.unknown` (error)

Every link to the site leads to one of its pages.

Errors for a link to a path under the site that is no page of it. Visitors would get a 404. Link to an existing page (the message suggests the nearest), or create it with lfm init. A path another server or build answers on the same host belongs under mounts in lfm-root.json.

## migrate

### `migrate.collision` (error)

A migrated page's folder is free.

Errors when the folder a page's URL names already exists and is not that page's own old folder. lfm migrate never writes into files it did not make. Move the folder away, then migrate.

### `migrate.config` (error)

Every Go config value has a place in the new config.

Errors when a Go lfm.json value cannot move as lfm migrate's table says: a data key that is also an lfm key, a checkout that names no URL, a field the new config has no place for, a value of the wrong shape. Moving it anyway would lose or change what the page says. Rename, move or remove the value in the Go project as the message says, then migrate.

### `migrate.deliverable` (warn)

A migrated deliverable keeps every decision Go's files held.

Warns when a deliverable's Go files held something its new format has no place for, or where Go and the new lfm sell it differently: a printable's concept (its Buyer, Promise and Contents belong in the page's concept.md now), a listing Go used for shops beside the page, a book's concept in Go's sections. lfm migrate moves what has one right answer and names the rest. Make the decision the message names, then compile.

### `migrate.duplicate` (error)

Each page's URL belongs to one Go project.

Errors when two Go projects declare the same url. A site has one page per URL, and lfm migrate places each page by its URL. Delete the stale project or correct its url, then migrate.

### `migrate.nested` (error)

No Go lfm project sits inside another one.

Errors when a folder with a Go lfm.json lies inside another Go project's folder, such as a copy made for review. Pages never contain pages, and a copy claims its parent's URL. Delete the copy (git keeps it), then migrate.

### `migrate.render` (error)

The migrated page renders what the old output shows.

Errors when the migrated page's body differs from the old output/ of its Go project: visible text, links, media, form controls or landmarks. The translation is wrong there, or the old output is stale. Compile the Go project with Go lfm and migrate again, or report the page to lfm.

### `migrate.template` (error)

Every Go template construct translates.

Errors when a Go template uses something lfm's templates cannot say the same way: a variable changed inside a loop and read after it, a printf verb other than %s, %d and %v, a function Go lfm did not offer. Rewrite that spot in the Go template so it says the same more simply, then migrate.

### `migrate.variant` (warn)

Copies of one partial across pages are one component.

Warns when copies of a partial differ between pages after translation in ways migrate cannot merge. Copies that differ only in which link is marked current (aria-current on it, or a marked element in its place), in relative links, or in up to four attribute values or texts become one component with those as inputs; copies whose element structure differs do not. Then the version most pages share becomes the shared component, and each page whose copy differs keeps its own copy written into the page; the finding names those pages. Make them call the shared component, passing what differs as inputs, and remove the copies.

### `migrate.write` (error)

lfm migrate --write changes only what git can undo.

Errors when --write is refused or fails: the folder is not in a git repository, its tree has uncommitted changes, or a file could not be moved. git is the undo of a migration, so every change must start from a commit. Commit or stash the changes (git init first if needed), then run lfm migrate --write again; after a failure, git restore . and git clean bring the project back.

## office

### `office.theme` (warn)

A deck's or document's theme is the product's own, not Office's default.

Warns when a deck's or a document's theme keeps a default Office theme: an accent, ink or muted colour from the Office palettes (2007 to 2010, 2013 to 2022, 2023 and later), or faces that are only Office's stock pair (Calibri with Cambria or Calibri Light, Aptos) or only the system's standard sans and serif. A buyer opens it and sees every template Word and PowerPoint start with. Choose the faces and the accent in the concept's Look from the product's world and its research.

## page

### `page.missing` (error)

Every page has a readable page.html.

Errors when a page folder has no page.html, or one lfm cannot read. Without its template the page cannot be built, so nothing of it ships. Add page.html beside the page's lfm.json, or check the file's permissions.

## paper

### `paper.concept` (warn)

deliverables/paper/concept.md plans the thesis, kind, outline, evidence and look.

Warns for missing or misplaced sections, a Thesis shorter than one claim, a Kind other than empirical, review, systematic-review, position and whitepaper, an Outline that is not a table of Section, Argument and Words with a whole number of words a row, an Evidence section that names no data or source, and Look lines lfm cannot read. The concept plans the argument and the evidence the paper rests on; every section is written against its row.

### `paper.config` (error)

A paper in deliverables/paper is configured in lfm.json.

Errors when deliverables/paper exists but lfm.json has no deliverables.paper, when it sells on its page without a download path of at least 16 lowercase letters, digits and single hyphens or with one a page of the site uses, when style names a citation style other than apa, ieee, vancouver, chicago and nature, when paper names a paper other than a4 and letter, when columns is not 1 or 2, or when offer names no offer in offers. The path is the only lock on the files.

### `paper.design` (warn)

Charts and tables show the data plainly.

Warns for charts with more than six series, bars for samples under 20 points where the points themselves belong, pie charts, axes without units, error bars the caption does not define, and tables wider than the text block. A reader judges the evidence by the figure before the text.

### `paper.faces` (warn)

The Look's families have every style and draw every character the paper uses.

Warns when a family has no bold face, the text family has no italic, a weight and style has two files, or the paper uses a character the text or heading family does not draw: a reader sees another font fill it in.

### `paper.figure-resolution` (warn)

Every raster figure prints sharp at its width in the column.

Warns when a raster figure has fewer than 300 pixels per inch at the width it takes in the column: print shows the pixels. Export it wider, or as SVG.

### `paper.figures` (error)

Figures, tables and equations are numbered, captioned and called out before they appear.

Errors when a cross-reference names no label, a label is defined twice, a figure, table or equation is never called out or appears before its first callout, a figure or table has no caption, a figure's image or a chart's data file is missing, or a chart names a column its data file does not have. Numbers follow the order of first callout, as journals number them. Resolution is paper.figure-resolution's.

### `paper.fonts` (error)

The Look's fonts are in deliverables/paper/fonts: static, embeddable and licensed.

Errors when a family the Look names has no regular face in deliverables/paper/fonts, a face is a variable font, cannot be read or forbids embedding, or the folder has no licence file. The PDF embeds every face it sets, and the HTML version serves them.

### `paper.layout` (warn)

Every page of the PDF holds its text, floats and footnotes within its margins.

Warns where a line runs past the text block, a figure or table could not be placed after its callout, a footnote does not fit on the page that refers to it, or a face is not embedded. The PDF is proven page by page, as every print lfm makes.

### `paper.length` (warn)

The paper is as long and as cited as its kind, each section as its Outline row plans.

Warns when the body is shorter or cites fewer references than its kind needs, or a section's words are far off its Outline row. Reviewers and readers judge a paper's weight by its kind first; write what is missing, or change the Outline row if the plan changed.

### `paper.references` (error)

Every reference is real, cited, verified and complete.

Errors when a citation names no entry in references.bib, an entry is never cited, a cited entry has no record in references.lock or its title, first author or year differ from the record, the work was retracted, or an entry lacks a field its type needs (an article its journal, a book its publisher). Invented references are the worst failure of a written paper: lfm paper cite fetches each work's record from Crossref, arXiv or OpenAlex and writes the entry and its record; compile reads the lock and never fetches.

### `paper.source` (error)

paper.md parses: front matter, sections, math, captions and notes.

Errors for front matter lfm cannot read, without a title or with an author without a name, an author's placeholder name, affiliation or reserved email address, an ORCID whose check digit is wrong, headings deeper than ###, section labels that do not start with sec:, display formulas without a closing $$ or with text after it, a chart fence that is not closed, caption lines under no table, images inside a paragraph, footnotes referred to but not defined, defined but never referred to or defined twice, and brackets that mix citations and cross-references. A paper that does not parse ships nothing.

### `paper.structure` (error)

The paper has its kind's sections in order, an abstract, keywords and its statements.

Errors when a section the kind requires is missing or out of order (IMRaD for an empirical paper, PRISMA 2020 for a systematic review), the abstract has fewer than 150 or more than 250 words (an executive summary more than 300), there are fewer than 3 or more than 8 keywords, the paper names no author, there are several authors or an email but none is marked corresponding with an email, or an empirical paper does not state data availability, funding and conflicts of interest. Length is paper.length's.

### `paper.writing` (warn)

The paper reads as its authors wrote it: defined terms, exact statistics, cited claims.

Warns for abbreviations used before they are defined, statistics not written as APA 7 writes them (an exact p value, no leading zero for values that cannot exceed 1, confidence intervals in brackets), the tells of generated text every deliverable's prose is read for (stock phrases, words that grew far more frequent in papers since chatbots wrote them, constructions repeated), and sentences in the introduction and discussion that make a claim with no citation. Hedging that states real uncertainty stays.

## perf

### `perf.budgets` (warn)

What a phone downloads, and the DOM, stay within the page's budgets.

Warns when what a phone downloads for the page exceeds its budget. The defaults follow the page's intensity: at balanced CSS 20 KiB and JavaScript 50 KiB (inline and files), images 3,000 KiB, video 8,000 KiB, and 400 KiB of images and video for the first screen; restrained allows 30 KiB of JavaScript, 1,500 KiB of images, 4,000 KiB of video and 300 KiB for the first screen; immersive 40 KiB of CSS, 150 KiB of JavaScript, 6,000 KiB of images, 20,000 KiB of video and 1,000 KiB for the first screen. Or when the page has more than 1,500 elements or nests deeper than 32 levels. Images count as the srcset candidate a 390 px phone picks for each image's laid-out width; each file counts once, and files on other origins are not known. Each byte and element costs download, parse and layout time on the phones many visitors use. Remove what the page does without, compress and resize media; a page with a reason to be larger raises its own in budgets (cssKiB, jsKiB, imageKiB, videoKiB, firstScreenKiB, elements, depth) in lfm.json; in a site, only up to lfm-root.json's.

### `perf.font-assets` (warn)

Font files stay within 128 KiB each and 256 KiB in total, and browsers can read them.

Warns when a font file the page's @font-face rules load exceeds 128 KiB, when all of them together exceed 256 KiB, when a file declares more than 8 MiB of uncompressed font data, and when its container is broken (tables outside the file, wrong lengths, an unknown signature). Text waits for these downloads or reflows after them on slow connections, and a broken font falls back silently. Drop unused families and weights, or use WOFF2 language subsets where the licence allows.

### `perf.fonts` (warn)

@font-face rules, font formats and font preloads are complete and consistent.

Warns for @font-face rules without a usable family or source, with font-display missing, auto or block, sources whose format() disagrees with their bytes, no WOFF2 source, preloads with the wrong as, type or CORS mode or for no face the page's CSS uses, and more than two font preloads. The rules are read as the browser parses them, so a descriptor it drops counts as missing. Broken faces fall back silently, invisible text waits for the download, and wrong preloads fetch a font twice or delay critical CSS. Serve WOFF2, choose font-display deliberately, preload only the faces needed immediately with as=font crossorigin, and match the exact URL used in CSS.

### `perf.frame-loop` (warn)

Animation frame loops stop when their work is done.

Warns when a script still asks for an animation frame on every frame after load and a scroll through the page. lfm runs the page's scripts at phone size (390×844) through load and two seconds of virtual time, then scrolls through the page a screen at a time, giving each position a second. A loop that never stops runs sixty times a second while the page is open, on screen or not: it drains the battery and warms the phone. Stop the loop when the animation ends or its element leaves the screen (an IntersectionObserver), and do not start it with reduced motion asked for; for steady motion use CSS animations of transform and opacity.

### `perf.html-heavy` (warn)

The HTML stays clear of the 2 MB limit (a warning from 1,800,000 bytes).

Warns from 1,800,000 bytes of uncompressed HTML, before perf.html-size refuses the page. Ship large media and fonts as files.

### `perf.html-size` (error)

The HTML stays under 2,000,000 bytes, uncompressed.

Errors above 2,000,000 bytes of uncompressed HTML; the finding lists the largest embedded data URLs. Googlebot stops reading HTML around 2 MB, and every byte delays the first render on a phone. Ship large media and fonts as files; compression does not change this limit.

### `perf.image-assets` (warn)

Image files stay within 512 KiB, 4,096 px on an edge and 12 megapixels.

Warns for an image file the page loads (any srcset candidate, poster or CSS background) over 512 KiB, a raster over 4,096 px on an edge or 12 megapixels, and an img source more than twice its width and height attributes on both axes. Oversized images waste mobile data and memory and slow the largest paint. Resize and re-export each source for its largest real display size and pixel density, or add responsive candidates.

### `perf.images` (warn)

Images reserve their space and use consistent loading hints.

Warns for img elements without a valid width and height, images both loading=lazy and fetchpriority=high, and lazy images whose bytes are embedded in the HTML. Without dimensions the page jumps as images load, which hurts reading and Core Web Vitals. Set width and height (lfm fills them for a local raster image when author CSS sizes both axes or neither), and drop lazy on the hero image.

### `perf.inline-assets` (warn)

No embedded data URL takes more than 32 KiB, and no srcset embeds its candidates.

Warns when one embedded resource takes more than 32 KiB of the HTML across its occurrences, or when srcset candidates are data URLs. Embedded bytes cannot be cached on their own, and every srcset candidate downloads although the browser shows one. Let lfm pack assets automatically, or ship the source as a file.

### `perf.interval` (warn)

Repeating timers run at most ten times a second.

Warns when a timer repeating more often than every 100 ms is still running after load and a scroll through the page. lfm runs the page's scripts at phone size (390×844) through load and two seconds of virtual time, then scrolls through the page a screen at a time, giving each position a second. Such a timer wakes the processor all the time, whether or not anything changes. Animate with CSS or requestAnimationFrame, which pause off screen, and clear the timer when its work is done.

### `perf.layout-animation` (warn)

Animations and transitions change transform and opacity, not layout.

Warns when an element runs a keyframe animation or a transition that changes a size, a position, spacing, a border width or a text metric (width, height, top, margin, padding, font-size and the like). The browser lays the page out again on every frame of it, on the main thread: animations stutter on phones and keep the processor busy. transform and opacity move, scale and fade without layout. Animate transform (translate, scale) and opacity instead. Shapes inside an SVG drawing are left out: they repaint the drawing, not the page's layout.

### `perf.offscreen-video` (warn)

Video a script plays pauses when it leaves the screen.

Warns when a script plays a video that keeps playing while it is entirely off the screen. lfm runs the page's scripts at phone size (390×844) through load and two seconds of virtual time, then scrolls through the page a screen at a time, giving each position a second. A playing video decodes frames on every refresh, seen or not. Pause it when it leaves the screen and play it when it comes back, with an IntersectionObserver.

### `perf.passive-listener` (warn)

Touch and wheel listeners let the page scroll without waiting for them.

Warns when a script adds a touchstart, touchmove, wheel or mousewheel listener that is not passive (passive: false, or no passive on an element other than the window, the document and the body) and that never calls preventDefault. The browser must run such a listener before every scroll it starts, in case it cancels it: scrolling waits for the script. Lighthouse judges listeners by the same test of their source. Add { passive: true }.

### `perf.scroll-layout` (warn)

Scroll listeners do not force a layout.

Warns when a scroll listener changes the page and then reads its geometry (getBoundingClientRect, offsetTop, scrollHeight and the like) in the same event, so the browser lays the page out again on every scroll event, which fire many times a second. lfm runs the page's scripts at phone size (390×844) through load and two seconds of virtual time, then scrolls through the page a screen at a time, giving each position a second. Use an IntersectionObserver for what comes into view, or read the geometry first and write in a requestAnimationFrame.

### `perf.transition-all` (warn)

Transitions name the properties they animate.

Warns when an element transitions all properties (transition: all, or a transition without a property). Every property that changes then animates, layout ones included, and a hover or class change can start dozens of animations no design asked for. Name the properties, such as transition: transform 200ms, opacity 200ms.

### `perf.video` (warn)

Video below the first section loads on demand; autoplay video plays inline.

Warns when video below the first content section has autoplay or preload=auto, and for autoplay without playsinline. Eager downloads delay the first screen, and phones open autoplay video full screen without playsinline. Use a poster, preload="none" and start playback when it scrolls into view; set muted and playsinline.

### `perf.viewport` (warn)

One mobile viewport that keeps zoom.

Warns for a missing or repeated viewport meta tag and for user-scalable=no or 0. Without it phones render a shrunken desktop page; without zoom, visitors with low vision cannot read it. Use <meta name="viewport" content="width=device-width, initial-scale=1">.

### `perf.will-change` (warn)

will-change is kept for a few elements about to animate.

Warns when will-change is set on the root or the body, or when the elements that carry it cover more than three phone screens together. Each such element is kept in a layer of its own, its pixels held in graphics memory for as long as the rule applies: on phones that memory runs out, and the page slows down instead of speeding up. Set will-change only on an element about to animate, or leave it out: transform and opacity animations get their layer anyway.

## printable

### `printable.art` (error)

The pictures the plan calls for are in the printable.

Errors when concept.md's Art line for the printable names pictures and no page holds one at least 20 mm on each side (an image or a drawing, not an icon or a rule). A product planned with art and shipped without it is the typed form buyers scroll past. Add the art where the Spark shows, the cover first, or decide Art: none: and why.

### `printable.broken-words` (warn)

Words break at a hyphen, or not at all.

Warns when a line breaks inside a word without a hyphen, as overflow-wrap: anywhere or word-break: break-all do to a word too long for its column: Schädlingsbekämp | fer reads as two words. Let it hyphenate instead: hyphens: auto, with the page's language (lang), breaks at a syllable and prints the hyphen, as does a soft hyphen (&shy;) written into the word. Or give the word room: a wider column or a shorter word.

### `printable.config` (error)

deliverables.printable says how the printable sells.

Errors when a page has a printable and lfm.json has no deliverables.printable, when its sell is not page, shops or bundle, or when its offer names no offer in offers. Set the keys lfm config deliverables.printable describes.

### `printable.contrast` (warn)

Printed text stands out from what it is printed on.

Warns when text has less contrast with its background than WCAG asks (4.5:1, or 3:1 for large text), measured on the painted page: ink on paper fades further on home printers. Darken the text or lighten what is behind it.

### `printable.cut-pages` (warn)

An edition asks the buyer to cut out four pages or fewer.

Warns when more than four pages of an edition are marked data-cut. Cutting is the part buyers skip and complain about; each page to cut out costs goodwill. Combine them, or make some of them pages to fill in instead.

### `printable.data` (error)

Every data file is JSON the template can read.

Errors when a file in deliverables/printable/data/ is not valid JSON, or its name cannot be read as data.<name> (letters, digits and _, starting with a letter). The printable cannot render. Fix the JSON at the line given, or rename the file.

### `printable.files` (error)

Every image and font the printable uses is in its folder.

Errors when an image or a font the printable names is not a file lfm can find, or a font family is named that no @font-face of the printable declares. It would print without it, or in another font. Add the file, fix the path, or declare the font.

### `printable.fonts` (error)

Every character is drawn by the printable's own fonts.

Errors when a font of the printable lacks characters its text uses: they print in lfm's fallback font, or as empty boxes where it lacks them too (Arabic, Chinese). Invisible characters (a soft hyphen, a bidi isolate) need no glyph. Use a font that has them, or add one that does after it in font-family.

### `printable.lines` (error)

Printed lines are thick and dark enough to show.

Errors when a visible border is thinner than 0.5 pt or lighter than 35 % grey. Home printers drop such lines, so a form's write-in lines or a table's grid vanish. Make the line thicker or darker.

### `printable.look` (warn)

The printable is set in the concept's typefaces and colours.

Warns when, once the page has a concept, the printable sets text in a typeface its Type table does not declare, or prints a colour its Palette does not hold (tints of a declared colour pass, and greys, which are black ink at a lower density). The product a buyer gets after paying looks like the page that sold it, and its look comes from the research like the page's, not from what a planner usually looks like. Use the concept's typefaces and colours, or change the concept first.

### `printable.markup` (error)

The printable's HTML is read as it was written.

Errors when the rendered pages hold markup an HTML parser repairs: a block inside a paragraph, text directly in a table, nested links. The PDF is laid out from what the parser builds, which is not the page lfm checked. Fix the markup at the line given.

### `printable.overflow` (error)

Everything on a page fits on its paper.

Errors when text or an element runs past the edge of its page. Each page is cut at the paper's size, so what runs past is not printed. Shorten the content, make it smaller, or split it over two pages.

### `printable.page-counts` (warn)

Editions of one paper have the same pages.

Warns when two editions of one paper size have different page counts, such as a color and an ink-saving A4. Variants change how pages look, not which pages there are; a buyer switching between them loses their place. Make the variants differ in style only.

### `printable.pages` (error)

Every printed thing is on a page.

Errors when the template prints text or an element outside a top-level <section>, or an edition has no pages at all. Each top-level <section> is one page of the PDF; anything between them would print nowhere. Move it into a section, or remove it.

### `printable.proof` (error)

The PDF shows every page as it was checked.

Errors when the written PDF, rendered back, shows a page visibly otherwise than lfm laid it out and checked it: something the page's CSS uses prints differently (a mask, a background pattern). The buyer would get another page than the one checked. Do without that effect on the page named, or report it to lfm with the printable. Also errors when the PDF would not be accessible as PDF/UA-1 requires: a character no font of the printable draws, a heading or a link without text, an image without alternative text.

### `printable.refs` (error)

Every page reference and internal link finds its target.

Errors when a page-ref or a link to #id names an id no page has, or two elements share an id. Page numbers in a contents page and links in the tablet edition come from these ids; a wrong one prints a blank number or a dead link. Give the target its id, or fix the reference.

### `printable.resolution` (error)

Every image has at least 150 dpi as printed.

Errors when a photo or raster image has fewer than 150 pixels per inch at the size it prints. It prints visibly blurred or blocky. Use a larger image, or print it smaller.

### `printable.safe-margin` (error)

Text, images and lines keep 6.35 mm from the paper's edge.

Errors when text, an image, an SVG or a visible border comes within 6.35 mm (a quarter inch) of the paper's edge. Home printers cannot print there, so it comes out cut. Keep it inside the page's padding; a background meant to run to the edge goes on an element marked data-bleed.

### `printable.sharpness` (warn)

Every image has 300 dpi as printed.

Warns when a photo or raster image has fewer than 300 pixels per inch at the size it prints. It prints softer than the text around it. Use a larger image, an SVG, or print it smaller.

### `printable.space` (warn)

Every page uses its paper.

Warns when a page after the cover leaves more than a third of its height empty: no text, no lines to write on, no picture, no filled box in one stretch. Buyers pay for pages that work, and a half-empty page reads as filler. Give the page's job the room: more rows or lines to write on, larger boxes, the next part moved up; or join two thin pages into one. A page-wide background does not count as filled.

### `printable.text-size` (error)

Printed text is large enough to read and write next to.

Errors when text prints below 10 pt on paper, or 12 pt on the tablet edition, where pages are seen smaller than printed. Smaller text is hard to read on paper and impossible to write beside. Make it larger, or say less.

## public

### `public.collision` (error)

Every public file ships under a name of its own.

Errors when a file from public/ (_public/ in a site) would ship to the same address as another output, including names that differ only in case, or into _assets/, which lfm names by content. One of them would be lost. Rename or move the file.

### `public.outside` (error)

Public files are inside the site.

Errors when a file in public/ (_public/ in a site) is a symlink to something outside the site, which would publish a file the site does not hold. Copy the file in instead of linking to it.

## research

### `research.balance` (warn)

The research a page stands on meets its minimums and is not dominated by one source.

Warns when the research a page stands on (its site's _research/ and its own research/) misses its minimums or is dominated by one source: 60 voices from 5 platforms and 12 competitor pages, no platform above 40% of the voices, no single day holding 30% of the dated voices. A narrow sample makes every design decision rest on one corner of the market. Collect more from underrepresented platforms. When the market is truly that small, name the shortfall in a batch heading: it halves the minimums, never lower, and never the dominance limits.

### `research.format` (warn)

Research files follow the exact format of the lfm-research skill.

Warns for research files that do not follow the format of the lfm-research skill. Every heading, field and ID in human-voices.md and competitor-analysis.md is parsed: batch headings, voice and peer headings, quote blocks, source URLs, peer facts and the grid table. A malformed entry cannot be cited reliably and usually means text was paraphrased or merged. Fix the named line to match the format lfm skills research prints; quote lines always start with ">".

### `research.substance` (warn)

Research entries are plausible: real dates, no duplicates, no template placeholders.

Warns for research entries that are implausible: dates in the future or out of order, sources fetched outside their batch without import provenance, the same quote or the same competitor recorded twice (in a page's research or its site's), leftover template placeholders, and a competitor grid that no longer adds up to the number of peers. These are the traces of copied, invented or stale entries. Correct the entry from its source, delete a duplicate added in this session, or recount the grid.

## script

### `script.console` (warn)

The page's scripts log no console error on first load.

Warns when a script calls console.error on first load. lfm runs the page's own scripts at phone size (390×844) through DOMContentLoaded, load and two seconds of virtual time, against a DOM its engine lays out; scripts from other sites are not run and no request leaves the build. A logged error is a script reporting that something it needs failed. Fix what it names, or log it at a lower level when nothing failed.

### `script.error` (error)

The page's scripts run without an uncaught error on first load.

Errors when a script throws on first load, or rejects a promise nothing handles, as a visitor's console would show it, with the script's path, line and column. lfm runs the page's own scripts at phone size (390×844) through DOMContentLoaded, load and two seconds of virtual time, against a DOM its engine lays out; scripts from other sites are not run and no request leaves the build. A script that throws stops everything after it: menus, forms and checkout. Fix the error at the named line.

### `script.request` (error)

Every local file the page's scripts ask for exists.

Errors when, on first load, a script fetches a file of the site that the build does not serve, or loads one through a script, image or stylesheet it adds (HTTP 404): a generated file that is missing or a mistyped path. lfm runs the page's own scripts at phone size (390×844) through DOMContentLoaded, load and two seconds of virtual time, against a DOM its engine lays out; scripts from other sites are not run and no request leaves the build. Ship the file or correct the path.

### `script.unverified` (warn)

Every API the page's scripts use is one lfm's checks run.

Warns when a script uses part of the web platform lfm's script engine does not implement yet, named in the finding (an Intl service, web workers, custom elements, canvas drawing), or a name only a script from another site would define. What follows from it is not checked: the page with scripts may differ from what the checks saw. lfm runs the page's own scripts at phone size (390×844) through DOMContentLoaded, load and two seconds of virtual time, against a DOM its engine lays out; scripts from other sites are not run and no request leaves the build. Use the simpler way where one exists; otherwise report the API to lfm, which implements what pages use.

## seo

### `seo.content` (warn)

One visible main landmark with readable text in the initial HTML.

Warns when no visible <main> (or role=main) exists or several do, when the main content has no text a crawler can read without running scripts, or when all of it sits in data-nosnippet containers. Search engines and AI answers quote what the HTML holds, and screen reader users jump to <main>. Render the primary content in <main>, as text.

### `seo.duplicates` (warn)

Indexable pages have their own title, description and canonical URL.

Warns when two indexable pages share a title, a meta description or a canonical URL; pages with noindex and error pages are left out. Search engines show one of such pages and drop the other, and visitors cannot tell them apart in results. Give each page a title and description that say what only it offers, and its own canonical URL (a page that points its canonical at another on purpose should say noindex or be that page).

### `seo.headings` (warn)

A visible h1, and headings that do not skip levels or stand empty.

Warns when no visible h1 exists, when levels skip (h2 to h4) or start below h1, or when a heading has no readable text or name; hidden headings do not count. Screen reader users and search engines read the outline to understand and navigate the page. Pick levels for the structure and sizes with CSS; more than one h1 is allowed.

### `seo.hreflang` (warn)

Language versions of a page link to each other, each by a valid language code.

Warns when a page's <link rel="alternate" hreflang> links break the rules search engines hold them to: a code that is not a language (en, de-AT, zh-Hant) or x-default, one code twice, no link to the page itself, or a linked page that does not link back. Search engines ignore versions that do not confirm each other. On a site lfm builds, give each version the same translationKey in its lfm.json and lfm writes the links; a handwritten link beside them is reported.

### `seo.indexability` (warn)

No robots directive keeps the page out of search or stops crawlers following its links.

Warns for noindex, none or nofollow in a robots, googlebot or bingbot meta tag or an X-Robots-Tag header. A public page that cannot be indexed gets no search traffic, and nofollow hides the pages it links to. Remove the directive from public pages; keep it, and turn this rule off, on private or test pages. An error page (404.html) may say noindex.

### `seo.lastmod` (warn)

Sitemap dates agree with the pages' own modification dates.

Warns when a sitemap lastmod and the page's WebPage or Article dateModified name different days, or either is not an ISO 8601 date. An entry is matched to the one page with that canonical URL, else by its path; on a site lfm builds, the lastmod is the page's updated. Search engines use the dates to decide what to crawl again. Publish one date in both places: in lfm's jsonld config, write dateModified as {{ page.updated }}.

### `seo.listing` (warn)

A title, a description and the page's language, as search results show them.

Warns for a missing or empty title or description, a repeated description or one outside <head>, and a missing or malformed html lang. Search engines show the title and description in results, and browsers and screen readers pick voices, hyphenation and translation from the language. Render <title>, <meta name="description"> and <html lang>; in an lfm template, from the page's config: <html lang="{{ page.language }}">.

### `seo.metadata` (error)

One title and one exact HTTPS canonical URL, in <head>.

Errors for a repeated title or one outside <head>, and for a missing, repeated or misplaced canonical link, or one that is not the page's public HTTPS URL without query or fragment, or differs from the url lfm.json gives the page. Search engines index the canonical URL and show the title; a wrong one hides the page or splits its ranking. Render <title> and <link rel="canonical" href="…"> with the page's own URL once, in <head>; in an lfm template, href="{{ page.url }}".

### `seo.sitemap` (warn)

The sitemap lists each indexable page once, by its canonical URL.

Warns, for sites lfm did not build, when a sitemap entry differs from the page's canonical URL, repeats a URL, omits an indexable page's canonical URL, or lists a noindex page. Conflicting signals hide the intended URL in search. List each indexable canonical URL exactly once. Sites lfm builds get their sitemap from the page graph.

### `seo.snippets` (warn)

No robots directive suppresses or shortens the page's search snippet.

Warns for nosnippet and max-snippet limits. They remove or cut the text preview in search results and keep the page out of AI answers, which lowers clicks. Remove unintended limits; keep a deliberate one and turn this rule off for that page.

### `seo.social` (warn)

Open Graph and X card fields are present, single, in <head>, and name this page.

Warns for missing og:title, og:type, og:url or og:image, fields outside <head> or with the wrong attribute (property= for og:*, name= for twitter:*), empty or repeated single-value fields, and an og:url that is not the page's canonical URL. A shared link without them shows as a bare URL, which few people click. Render the Open Graph fields in <head> from the page's config.

### `seo.social-url` (error)

Share URLs and images are public absolute URLs.

Errors when og:url, og:image, twitter:image or twitter:url is not an absolute http(s) URL a visitor anywhere can reach: relative, a data: URL, a local or private host, credentials or a fragment. Platforms fetch these from their own servers, so the preview breaks. Use the page's public URL and a deployed image file.

### `seo.updated` (warn)

A page's updated date moves when its own content does.

Warns when a page's own words changed (its page.html or the content keys of its lfm.json, read in canonical form) since lfm last saw its updated date, and that date is before today. The date is the page's sitemap lastmod, which search engines trust only while it moves with real changes; edits to _shared/ components and lfm-root.json do not count. Set updated to today when readers would call the change significant. lfm keeps what it saw in .lfm/updated: without that record, as in a fresh clone, there is nothing to remind of.

## sharing

### `sharing.card` (warn)

The share image is a large X card at 1200 by 630 pixels.

Warns when the page has an og:image but no summary_large_image X card, when twitter:image is another image than og:image, and when the image is not 1200 by 630 pixels. Platforms then show different or cropped previews of one link. Use one 1200x630 image for both, or declare a player or app card on purpose.

### `sharing.discord` (error)

Discord component embeds are valid JSON within Discord's limits.

Errors for more than one discord:component-embed, one outside <head> or of another type, linked JSON on an unrelated host, a script with src, JSON that is malformed, has duplicate keys or exceeds 3,000 bytes, a root that is not one Container, component types or nesting Discord does not allow, button keys it does not know, buttons without label or link style 5, URLs that are not public or too long, more than 40 components or 10 gallery items. Discord rejects the whole payload on one bad field and falls back to the plain preview.

### `sharing.discord-return` (warn)

A Discord component embed offers a link back.

Warns when a valid Discord component embed has no enabled link button. People who see the preview then have no direct way to the page, a result or a next step. Add one link button that continues the visit.

### `sharing.discovery` (error)

Platform share tags are single, filled and point at public media.

Errors for a platform share field that is repeated or empty (twitter:player, snapchat:sticker, fc:miniapp, fediverse:creator, the Slack label and data pairs, …), for audio, video, stream and oEmbed URLs that are not public absolute URLs, and for media dimensions that are not positive whole pixels. Platforms then pick one of several values, or show a plain link. Keep one filled value per field and point media at deployed public files.

### `sharing.farcaster` (error)

Farcaster mini-app embeds are valid and launch with an image.

Errors for fc:miniapp or fc:frame JSON that is malformed or has duplicate keys, a version other than "1", no button title, an action other than launch_miniapp or launch_frame, targets that are not https, an image URL over 1,024 characters, and a shipped image that is not PNG, JPEG, GIF or WebP, 10 MB or larger, or not 3:2 within 600x400 to 3000x2000 pixels. Farcaster clients drop an invalid embed. Fix the reported field; legacy fc:frame=vNext is left alone.

### `sharing.media` (warn)

Share images state their size and alt text, and the size is true.

Warns when an og:image lacks og:image:alt, og:image:width or og:image:height after it, when twitter:image has no twitter:image:alt, and when the stated size differs from the image lfm ships. Platforms lay out the card from the size before fetching, and read the alt text to people who cannot see it. State the real size and a useful description; an empty alt on purpose is kept.

### `sharing.placement` (warn)

Platform share tags sit early in <head>, in the form crawlers read.

Warns for platform tags outside <head> or with the wrong attribute (property= for snapchat:, name= for the others), share tags that start after the first 32 KiB of HTML, a Slack label without its data, an unknown or legacy X card type, an oEmbed link outside <head>, and a Content-Security-Policy meta tag with frame-ancestors, which browsers ignore there. Crawlers read only the initial <head>, often only its first kilobytes. Put share tags early in <head>, before bulky inline CSS.

### `sharing.snapchat` (error)

Snapchat stickers are public 400x400 PNG or WebP files under 1 MB.

Errors for a snapchat:sticker URL that is not public and a shipped sticker that is not PNG or WebP, is 1 MB or larger, or is not 400 by 400 pixels. Snapchat refuses other stickers, so the share fails. Export the sticker to the spec.

### `sharing.unchecked` (warn)

Platform media and payloads are files lfm ships, so their limits are checked.

Warns when a Discord JSON file, a Farcaster image or a Snapchat sticker is not a file this site ships, or its size cannot be read. lfm never fetches remote files, so nothing about their format, size or limits was verified. Ship them with the site, or check them in the platform's own preview debugger.

### `sharing.x-player` (error)

X player cards have an https player, a poster and a size.

Errors when twitter:card=player lacks a public https twitter:player, positive whole twitter:player:width and height, or a public twitter:image poster. X then shows a plain link or a broken frame. Declare every player field in <head>, and allow framing on the player's own route.

### `sharing.x-player-fallback` (warn)

X player cards say what they show to clients without the player.

Warns when a player card has no title or description (twitter: or og:), and when twitter:player is declared without twitter:card=player. Clients that show a poster or a link need the text, and the player is ignored without the card type.

## site

### `site.empty` (error)

A site has at least one page.

Errors when a folder with lfm-root.json holds no page: nothing would be built or published. Create a page inside the site with lfm init <name>.

### `site.structure` (error)

The site's folders follow its layout rules.

Errors when a folder breaks the layout lfm builds from: a page inside another page, a folder lfm does not know (an unknown _ name, or _shared/ outside the root), a file in a folder that holds only pages, a folder name that is not a slug and so cannot be an address, or a symlink cycle. Move or rename it as the message says.

## skills

### `skills.install` (error)

The skills are installed where agents load them.

Errors when lfm skills install cannot write a skill where agents load them: a folder it may not write (a sandbox, a read-only checkout) or a copy it cannot read. Nothing is replaced half-way. Run it where the folder is writable, or install into another folder. A harness sandbox that keeps every such folder read-only is skills.sandbox's.

### `skills.sandbox` (warn)

Skills a harness's sandbox keeps from being installed are still one command away.

Warns when lfm skills install runs inside a harness's sandbox (Codex's) that keeps every folder the harness loads skills from read-only: nothing was installed. lfm skills <topic> prints the same text, and lfm init installs the skills into every new page; to install them here, the user runs lfm skills install once outside the sandbox.

## social

### `social.fonts` (warn)

A share card's text has a font to be drawn with.

Warns when a share card (an SVG rendered into the preview image) has text but the site has no TrueType or OpenType font for it, so the text would be missing from the image. Put the font as .ttf or .otf beside the card or in a _shared/ component folder.

## spreadsheet

### `spreadsheet.compat` (error)

A second engine computes the written files as lfm does.

Errors when an independent engine recalculating the written .xlsx files disagrees with the values lfm cached: numbers beyond a relative 1e-12, text, logical values or errors that differ, naming the cell, both values and the formula. A formula one app computes differently breaks the template for its buyers; rewrite it with the portable functions.

### `spreadsheet.concept` (warn)

deliverables/spreadsheet/concept.md plans the buyer, promise, tabs and look.

Warns for missing sections, a buyer without "Not for:", a Tabs table that does not list every sheet of workbook.json by key with its job, and a Look without an Accent. The concept is the brief the sheets are built against.

### `spreadsheet.config` (error)

A spreadsheet in deliverables/spreadsheet has its download path in lfm.json.

Errors when deliverables/spreadsheet exists but lfm.json has no deliverables.spreadsheet, when it sells through the page without a download path of at least 16 lowercase letters, digits and hyphens or with one a page of the site already uses, or when its offer is not in offers. The path is the only lock on the files. Use the fresh path the fix prints.

### `spreadsheet.formulas` (error)

Every formula parses, uses portable functions and computes without errors.

Errors for formulas that do not parse, use functions Excel, Google Sheets and LibreOffice do not all compute the same way (XLOOKUP, FILTER, LET, QUERY, TEXT), name columns or cells that do not exist, refer to themselves, return #DIV/0!, #N/A, #VALUE!, #REF! or #NUM! for the blank template or any dataset, return a list, or differ from the values the workbook expects. lfm computes every formula on every compile; buyers judge a template by its first wrong total.

### `spreadsheet.guide` (error)

Every edition's start guide prints, and the listing images paint.

Errors when lfm cannot print an edition's start guide, the PDF buyers open first with the Google Sheets copy link, or paint the listing images from the real cells. These are lfm's own defects: report them to lfm with the workbook. The copy rules read the guide sheet's lines, as they read a page; lfm's own wording around them is not judged.

### `spreadsheet.package` (error)

Every written .xlsx is a package Excel opens without repair.

Errors when a written file breaks a rule Excel enforces with its repair prompt: a part without its content type or relationship, an orphan part, malformed XML, a sheet name Excel refuses, a defined name that is invalid or names no sheet, a dimension that is not the sheet's used range, a validation list over 255 characters or with unbalanced quotes, an empty conditional-format formula, a style index out of range, parts out of schema order, or a newer function without its _xlfn. prefix. These are lfm's own defects: report them to lfm with the workbook.

### `spreadsheet.sheets` (warn)

Every edition has its Google Sheets master linked.

Warns while deliverables.spreadsheet.sheets has no link for an edition or its example, or a link is not a Google Sheets document. Buyers get a copy link to the master; creating it takes the owner's Google account once: upload the .xlsx to Google Drive, open it with Google Sheets, share it as anyone with the link can view, and paste its address.

### `spreadsheet.use` (error)

The template survives what buyers do to it.

Errors when a total or report reads only part of a table column, so rows a buyer adds past it are left out, or when inputs do not look like inputs (an input cell without the input style, a formula cell with it). Text typed into a number, money, percent or date input needs no guard: lfm's files refuse it with a validation. Cover the table's full rows, and keep the input style for cells buyers type into.

### `spreadsheet.workbook` (error)

workbook.json describes editions, sheets, columns and datasets lfm can build.

Errors for JSON lfm cannot read, unknown fields, sheets without a key, name or valid kind, sheet names Excel refuses (over 31 characters, : \ / ? * [ ]) or that repeat, tables without rows or columns, columns or cells with an unknown type, enums without values, columns wider than Excel holds, dataset values of the wrong type, and texts missing an edition's language. A workbook that does not build ships nothing.

## template

### `template.bindings` (error)

Templates read only values that are set.

Errors when a template reads a value the page or site does not set, or calls a component with arguments it does not take. Every branch is checked against the real values, not only the one taken. Set the value in lfm.json, fix the name, or guard it with an if.

### `template.empty` (warn)

A template prints nothing where it expects content.

Warns when a printed value is an empty string, or a for loop has nothing to loop over and no else. The page then shows a gap (an empty heading, a list without items) that no check sees as wrong. Supply the content, guard an optional value with {% if %}, or give the loop an {% else %} for the empty case.

### `template.render` (error)

Every template expression can be computed.

Errors when an expression cannot be computed with the values it gets: arithmetic on text, an index out of range, a filter given the wrong kind of value. The page cannot render. Fix the expression or the value it reads.

### `template.structure` (error)

Template tags and HTML elements nest.

Errors when template blocks and HTML elements overlap: an {% if %} that opens inside one element and closes inside another, or an element that opens in one branch and closes outside it. Every branch must produce well-formed HTML. Close each block where its element closes.

### `template.syntax` (error)

Templates parse as Jinja and HTML.

Errors when a template does not parse: an unclosed tag or expression, an unknown statement, or HTML lfm cannot read around the template syntax. The page cannot render. Fix the template at the line given.

### `template.unused` (warn)

Every component is called somewhere.

Warns, when a whole site compiles, for a component in _shared/ that no page or component calls, in any branch. Dead components cost nothing on the page but mislead whoever reads the site next. Call it, or delete its folder.

### `template.value` (error)

Every printed value fits where it is printed.

Errors when a value cannot go where a template prints it: a list, object or other value that is not a string or number printed as text, or a component's HTML printed into a script or an attribute. Print a field of the value, loop over it, or pass values to the script instead.

## tools

### `tools.critical` (error)

Critical CSS is verified before it is given.

Errors when lfm tools critical cannot give a page's critical CSS: the page links no stylesheet, a stylesheet did not load, or the page laid out with only the critical rules shows a different first screen (the message names the element, the width and what moved). Nothing is written then: a critical stylesheet that changes the first screen would ship a broken first paint.

### `tools.image` (error)

Every image a tool is given becomes the variants asked for.

Errors when lfm tools images or icons cannot read or encode an image: a format it does not read, a corrupt file, or an icon source smaller than 512 px. The message names the file.

### `tools.input` (error)

A tool's input is one it can read.

Errors when the file, folder, URL or stdin a tool was given cannot be read, is not the kind of input the tool takes, or exceeds lfm's limits (8 MiB a file, 32 MiB in all). Nothing was done. The message says which and why.

### `tools.inspect` (warn)

A selector matches what it is meant to.

Warns when lfm tools inspect is given a selector that matches nothing on the page, or one browsers would not read as a selector. The fix names the page's classes and ids nearest to what was written.

### `tools.output` (error)

A tool writes where it is told to.

Errors when a tool cannot write its result: -o names a folder that cannot be made, a file that cannot be written, or a single file for several results. Nothing was written.

### `tools.read` (warn)

Prose keeps the reader with it: it moves, it resists, it feels.

Warns when lfm tools read finds fiction past the outer 2.5 % of human fiction of the same language on two judged measures or more: calm words throughout (intensity), little that stands against anything (contrast), a mood that never swings, a story whose passages say much the same (pace), time signposted again and again, restating, or sentences far shorter than human ones. Validated by leaving out whole books: no warning on 353 held-out human chapters. Each finding names the passage to redraft; the numbers are for diagnosis, not targets. Prose measures are shown until validated the same way.

### `tools.score` (error)

Every Lighthouse score meets the --min it was given.

Errors when lfm tools score is given --min and a page scores below it in a category, or the category could not be scored. The exit code is then 1, so a pipeline stops. The failing audits above say what to fix.

### `tools.shot` (warn)

Screenshots show the page whole.

Warns when lfm tools shot cannot show a page whole: it is taller than the image format holds, and was cut. Write it as .png or .jpg, or at --scale 1.

### `tools.slop` (error)

Prose does not read as generated.

Errors when lfm tools slop estimates that a text shares the habits of generated prose (score 50 or more, or the --max it was given). The estimate is calibrated so that about 1 to 2 % of human texts flag. The signals and passages it names are where to rewrite.

## ux

### `ux.captions` (warn)

A looping video that shows something says what it shows.

Warns for an autoplaying looping video with no caption or subtitle track, no figure caption and no aria-describedby, that is not marked decorative with aria-hidden="true". Visitors who cannot see it, or whose device does not play it, lose what it shows. Mark a decorative loop aria-hidden="true"; caption an informative one, or say in text next to it what it shows.

### `ux.disclosures` (error)

A details element's summary comes first and alone, and commands target the right element.

Errors for a details element with more than one summary or a summary that is not its first element, and for a built-in command (show-modal, close, request-close, the popover commands) aimed at an element that is not a dialog or a popover. Browsers then show their own toggle or the button does nothing. Put one summary first; point commandfor at the right kind of element.

### `ux.forms` (warn)

Form buttons say what they do, and number fields have valid bounds and starting values.

Warns for a button type browsers do not know, a button inside a form without a type (it submits the form), and number or range fields whose min, max, step or value is not a plain number, or whose value starts outside the bounds. A local action that submits the form loses what the visitor typed; invalid bounds make a task impossible. Set type="button" for actions and type="submit" for sending; write bounds as plain numbers.

### `ux.hidden-start` (warn)

The main heading is visible without waiting for scripts or animation.

Warns when the first visible h1, or an element around it, computes to opacity 0 or visibility hidden, or runs an animation whose first frame is invisible. Such headings wait for a script or an animation, so slow phones, crawlers and visitors without JavaScript see an empty first screen, and the largest paint comes late. Render the heading in its final state, and animate without hiding it.

### `ux.media` (warn)

Autoplaying audio or video starts muted.

Warns for audio or video with autoplay and without muted. Browsers block unmuted autoplay, and sound that starts on its own startles visitors and covers screen readers. Add muted, or start playback on a gesture.

### `ux.pause` (error)

Movement that lasts longer than five seconds can be paused.

Errors for an animation that runs longer than five seconds (or forever) on a box of 48 px or more, and for a looping autoplay video without controls, when the page has no control that pauses it. Moving content that cannot be stopped distracts visitors with attention disorders and stops screen magnifier users from reading (WCAG 2.2.2). Stop the motion within five seconds, or add a visible pause button, or give the video controls.

### `ux.reduced-motion` (warn)

What moves stops moving when the visitor asks for reduced motion.

Warns when an element still moves with prefers-reduced-motion: reduce: a keyframe animation that changes a position or transform, a transform or position transition of 400 ms or more, or smooth scrolling. Opacity and colour changes do not count. Visitors with vestibular disorders set this preference because movement makes them ill. Add @media (prefers-reduced-motion: reduce) with the reduced state the concept defines. A page with scripts is judged as its scripts leave it, loaded again with the preference set: what a script animates (element.animate) or scrolls smoothly counts too, and a script that stops the motion itself is trusted for what it stops.

### `ux.summary` (warn)

A details element has its own summary.

Warns for a details element without a summary: the browser shows a generic "Details" toggle that says nothing about what opens. Add a <summary> that names the content, as the first element.

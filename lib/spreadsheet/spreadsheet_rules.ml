open Lfm_base

let config =
  Rule.define "spreadsheet.config"
    "A spreadsheet in deliverables/spreadsheet has its download path in lfm.json."
    ~help:
      "Errors when deliverables/spreadsheet exists but lfm.json has no deliverables.spreadsheet, \
       when it sells through the page without a download path of at least 16 lowercase letters, \
       digits and hyphens or with one a page of the site already uses, or when its offer is not in \
       offers. The path is the only lock on the files. Use the fresh path the fix prints."

let concept =
  Rule.define "spreadsheet.concept" ~severity:Severity.Warning
    "deliverables/spreadsheet/concept.md plans the buyer, promise, tabs and look."
    ~help:
      "Warns for missing sections, a buyer without \"Not for:\", a Tabs table that does not list \
       every sheet of workbook.json by key with its job, and a Look without an Accent. The concept \
       is the brief the sheets are built against."

let workbook =
  Rule.define "spreadsheet.workbook"
    "workbook.json describes editions, sheets, columns and datasets lfm can build."
    ~help:
      "Errors for JSON lfm cannot read, unknown fields, sheets without a key, name or valid kind, \
       sheet names Excel refuses (over 31 characters, : \\ / ? * [ ]) or that repeat, tables \
       without rows or columns, columns or cells with an unknown type, enums without values, \
       columns wider than Excel holds, dataset values of the wrong type, and texts missing an \
       edition's language. A workbook that does not build ships nothing."

let formulas =
  Rule.define "spreadsheet.formulas"
    "Every formula parses, uses portable functions and computes without errors."
    ~help:
      "Errors for formulas that do not parse, use functions Excel, Google Sheets and LibreOffice \
       do not all compute the same way (XLOOKUP, FILTER, LET, QUERY, TEXT), name columns or cells \
       that do not exist, refer to themselves, return #DIV/0!, #N/A, #VALUE!, #REF! or #NUM! for \
       the blank template or any dataset, return a list, or differ from the values the workbook \
       expects. lfm computes every formula on every compile; buyers judge a template by its first \
       wrong total."

let compat =
  Rule.define "spreadsheet.compat" "A second engine computes the written files as lfm does."
    ~help:
      "Errors when an independent engine recalculating the written .xlsx files disagrees with the \
       values lfm cached: numbers beyond a relative 1e-12, text, logical values or errors that \
       differ, naming the cell, both values and the formula. A formula one app computes \
       differently breaks the template for its buyers; rewrite it with the portable functions."

let sheets =
  Rule.define "spreadsheet.sheets" ~severity:Severity.Warning
    "Every edition has its Google Sheets master linked."
    ~help:
      "Warns while deliverables.spreadsheet.sheets has no link for an edition or its example, or a \
       link is not a Google Sheets document. Buyers get a copy link to the master; creating it \
       takes the owner's Google account once: upload the .xlsx to Google Drive, open it with \
       Google Sheets, share it as anyone with the link can view, and paste its address."

let delivery =
  Rule.define "spreadsheet.delivery" "The download path stays unlisted."
    ~help:
      "Errors when a compiled page contains the spreadsheet's download path. Buyers reach it \
       through the checkout's after-payment redirect and the invoice email only. Remove the link \
       or text."

let listing =
  Rule.define "spreadsheet.listing" ~severity:Severity.Warning
    "deliverables/spreadsheet/listing.md holds shop texts every channel accepts."
    ~help:
      "Warns where a shop would refuse the listing: a title over 140 characters, more than 13 tags \
       or one over 20 characters, a description under 200 characters or with links, a price that \
       differs from the page's offer, or an AI section without the use, tools and statement. lfm \
       renders it into every shop's guide with the facts of the workbook."

let channels =
  Rule.define "spreadsheet.channels" ~severity:Severity.Warning
    "The shop packages meet each shop's limits."
    ~help:
      "Warns when a shop would refuse what lfm built: a file over Etsy's 20 MB, more files than \
       Etsy's five once zipped by edition, or a listing image over the 1 MB shops take. A refused \
       upload costs the sales the template was made for."

let package =
  Rule.define "spreadsheet.package" "Every written .xlsx is a package Excel opens without repair."
    ~help:
      "Errors when a written file breaks a rule Excel enforces with its repair prompt: a part \
       without its content type or relationship, an orphan part, malformed XML, a sheet name Excel \
       refuses, a defined name that is invalid or names no sheet, a dimension that is not the \
       sheet's used range, a validation list over 255 characters or with unbalanced quotes, an \
       empty conditional-format formula, a style index out of range, parts out of schema order, or \
       a newer function without its _xlfn. prefix. These are lfm's own defects: report them to lfm \
       with the workbook."

let use =
  Rule.define "spreadsheet.use" "The template survives what buyers do to it."
    ~help:
      "Errors when a total or report reads only part of a table column, so rows a buyer adds past \
       it are left out, or when inputs do not look like inputs (an input cell without the input \
       style, a formula cell with it); warns when text or an empty value typed into a numeric \
       input makes an error reach a total or report cell. Cover the table's full rows, keep the \
       input style for cells buyers type into, and guard an input at its first use: \
       IF(ISNUMBER(cell), cell, 0) or IFERROR."

let guide =
  Rule.define "spreadsheet.guide"
    "Every edition's start guide prints, and the listing images paint."
    ~help:
      "Errors when lfm cannot print an edition's start guide, the PDF buyers open first with the \
       Google Sheets copy link, or paint the listing images from the real cells. These are lfm's \
       own defects: report them to lfm with the workbook. The copy rules read the guide, the guide \
       sheet's lines included, as they read a page."

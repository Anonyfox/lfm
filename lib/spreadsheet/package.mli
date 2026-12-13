(** [spreadsheet.package] (rewrite/spreadsheet.md 6.2): a written .xlsx re-read part by part as an
    outside reader would, held to what Excel enforces with its repair prompt. It checks the writer,
    so every defect it finds is lfm's own. Native schema validation (libxml2) comes on top of this,
    not instead of it.

    - every part well-formed XML; content types for every part, none for a missing one;
    - relationships resolve, their ids are unique, and every part is reached from the package root
      (no orphan part);
    - sheet names: 31 characters, none of [: \ / ? * [ ]], not History, no apostrophe at either end,
      unique ignoring case;
    - defined names valid ([_xlnm.] built-ins or names Excel can define), unique per scope, their
      sheet in range and every sheet they name existing;
    - every sheet's [<dimension>] its true used range; rows and cells in order;
    - validation formulas at most 255 characters with balanced quotes, prompts at most 255;
    - conditional-format formulas never empty, their [dxfId] in range;
    - every style index in range, the style counts true, number formats declared;
    - shared-string indexes in range and their counts true;
    - formulas stored without [=], and newer functions with their [_xlfn.] prefix;
    - the parts Excel is strict about in schema order: worksheet, workbook, styles (and fonts,
      borders, cell formats, differential formats), charts and their series and axes. *)

val check : (string * string) list -> string list
(** [check parts]: each defect as a sentence naming the part, empty when the package is sound. *)

(** [lfm tools inspect] (rewrite/tools.md): DevTools for agents, from the model [lfm check] judges
    with. *)

type width = Phone | Tablet | Desktop

val parse_widths : string -> (width list, string) result
(** ["phone,desktop"]: the widths lfm lays pages out at, by name, each once. [Error] says what is
    wrong, for a usage finding. *)

val run :
  par:Lfm_par.t ->
  ?origin:string ->
  ?base:string ->
  ?widths:width list ->
  ?props:string list ->
  ?after:int ->
  ?select:string ->
  string ->
  Tool.t
(** With [select] (a CSS selector, matched as browsers match it), each of the first five matches
    (fifty in the JSON) at each width: its box, where it is against the first screen (or why it has
    no box), lfm's key computed values or the [props] asked (shorthands expanded), its text's
    contrast on the ground painted under it, glyphs its font lacks, its role and accessible name.
    Without, what each first screen shows (headings, ways to act, images) and whether the page
    scrolls sideways. One page only; a selector that matches nothing names the page's nearest
    classes and ids. The page as served; with [after], as its scripts leave it that many virtual
    milliseconds after load, at each width (matches paired by their order there). *)

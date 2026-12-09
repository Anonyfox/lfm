(** What a tool reads (rewrite/tools.md, section 4): one argument, a file, a folder, a URL or [-]
    for stdin, resolved the same way for every tool. Errors are [tools.input] findings that say what
    was wrong and what to give instead. *)

val is_url : string -> bool

val stdin_text : unit -> (string, Lfm_base.Diagnostic.t list) result
(** Stdin, at most 8 MiB. A terminal is no input: [-] there is an error, never a wait. *)

val pages :
  ?origin:string ->
  ?base:string ->
  string ->
  (Lfm_compile.Foreign.site * string list, Lfm_base.Diagnostic.t list) result
(** The pages an input names, with what they load, and notes for the summary (pages a sitemap listed
    that could not be read, or past the 512 read).
    - An [.html] file: that page with only what it loads ({!Lfm_compile.Foreign.page_file}).
    - A folder: every page in it.
    - A URL: that page, fetched with what it loads. A sitemap URL or file ([.xml] with [<urlset>] or
      [<sitemapindex>]): every page it lists.
    - [-]: a page on stdin; with [base] (a URL or a folder) its links resolve there, without it they
      are left unloaded. [base] with any other input is an error. *)

type kind = Markdown | Plain | Html
type text = { name : string; kind : kind; body : string }

val texts : string list -> text list * Lfm_base.Diagnostic.t list
(** Each input's text, by its name's extension ([.md], [.txt], [.html]); a URL is fetched as HTML;
    [-] is stdin. The inputs that could not be read are findings; the others are read anyway. *)

val locs : string -> string list
(** Every [<loc>] of a sitemap, unescaped. *)

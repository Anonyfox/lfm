(** The sans face lfm sets its start guides and listing images in: Go Regular, the engine's own
    fallback, with Go Bold beside it, so headings, labels and totals print bold (the fallback alone
    has no bold face and renders them regular). Both from golang.org/x/image, under the Go licence
    (data/fonts/LICENSE.txt). Browsers showing a preview fall through to the stack's next family. *)

val family : string
(** The CSS family name, quoted: ["\"lfm sans\""]. *)

val linked_css : string
(** The two [@font-face] rules naming the fonts by URL under {!files}' base. *)

val paths : (string * string) list
(** The fonts at the paths {!linked_css} names, for a printed guide's [Print.book ~files]. *)

val files : base:string -> Lfm_native.Style.file list
(** The fonts as files at [base ^ "fonts/…"] for painting with {!linked_css}; [base] ends in [/]. *)

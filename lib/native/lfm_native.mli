(** lfm's linked engines. Only this library calls the engines' archives (section 10). Every engine
    takes all of a compile's inputs in one call. *)

val width : int -> unit
(** Set the engine pool size between batches in dev. Cold compiles use the core count. *)

val collect : bool -> int
(** When under pressure, drop decoded URLs and SVG trees first. Purge free native pages on the
    caller and the engine pool. Returns the bytes retained by the SVG memo, including its keys and
    table. *)

val engines : unit -> (string * string) list
(** Each linked engine with its version, for [lfm version]: [native], [go], [esbuild]. *)

type problem = Engine.problem = { message : string; file : string; line : int; column : int }
(** A problem an engine found in the author's code, at their file when it knows one ([line] 0: no
    position). *)

(** Every engine call answers [Error why] when the engine itself failed: a malformed answer, a
    panic, or a request it could not read. Problems in the author's code are part of an [Ok]. *)

module Css = Css
module Js = Js
module Image = Image
module Provenance = Provenance
module Html5 = Html5
module Style = Style
module Paint = Paint
module Print = Print
module Script = Script
module Regex = Regex
module Predict = Predict
module Recalc = Recalc
module Xsd = Xsd
module Math = Math
module Bib = Bib
module Deflate = Deflate
module Watch = Watch
module Files = Files
module Term = Term

(** esbuild (native/go/main.go). *)

type loader = Js | Ts | Tsx | Jsx

type entry = { id : string; path : string; code : string; loader : loader }
(** [path] is the entry's real path (imports and npm packages resolve from its folder); [code] its
    rendered contents. *)

type output = { path : string; code : string }
(** Relative to the output folder: entries and the chunks they share. *)

type result = {
  outputs : output list;
  entries : (string * string) list;  (** Entry id to its output path. *)
  imports : (string * string list) list;
      (** Output path to the outputs it loads, statically or through [import()]. *)
  inputs : string list;
      (** The source files esbuild requested, absolute (an entry's imports, npm packages); rendered
          entries and modules came from memory. What the same request's answer depends on. *)
  errors : Engine.problem list;
  warnings : Engine.problem list;
}

val empty : result
(** No outputs, no findings: what a build that could not run leaves. *)

val bundle :
  minify:bool ->
  splitting:bool ->
  ?public:string ->
  outdir:string ->
  root:string ->
  ?modules:entry list ->
  entry list ->
  (result, string) Stdlib.result
(** esbuild: every page's JS in one build. With [splitting], code shared by entries becomes chunks
    emitted once. [modules] are served from memory like entries (rendered templates) but are not
    entry points. An image, font, media file or PDF a script imports is its URL there: an output of
    its own under [public] (["/_assets/"]), among the imports of what holds the URL, or a [data:]
    URL without [public]. A file outside [root] (the site), followed symlinks included, is not read.
*)

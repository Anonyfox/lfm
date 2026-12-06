(** lfm's linked engines. Only this library calls C (section 10). Every engine takes all of a
    compile's inputs in one call. *)

val engines : unit -> (string * string) list
(** Each linked archive with its version, for [lfm version]. *)

type problem = { message : string; file : string; line : int; column : int }
(** A problem an engine found, at the author's file when it knows one. *)

module Css : sig
  type sheet = { id : string; path : string; code : string }
  (** [path] is where the source lives: [@import]s resolve from its folder. *)

  type result = {
    id : string;
    code : string;
    errors : problem list;
    warnings : problem list;
    imports : string list;
  }
  (** [warnings]: invalid declarations CSS would drop silently. [imports]: every file read through
      [@import], for the dependency graph. *)

  val bundle : minify:bool -> sheet list -> result list
  (** Lightning CSS: [@import]s inlined, lowered for modern browsers, minified. *)
end

module Js : sig
  type entry = { id : string; path : string; code : string; loader : string }
  (** [path] is the entry's real path (imports and npm packages resolve from its folder); [code] its
      rendered contents. [loader] is [js], [ts], [tsx] or [jsx]. *)

  type output = { path : string; code : string }
  (** Relative to the output folder: entries and the chunks they share. *)

  type result = {
    outputs : output list;
    entries : (string * string) list;  (** Entry id to its output path. *)
    imports : (string * string list) list;  (** Output path to the chunks it imports. *)
    errors : problem list;
    warnings : problem list;
  }

  val bundle :
    minify:bool -> splitting:bool -> outdir:string -> ?modules:entry list -> entry list -> result
  (** esbuild: every page's JS in one build. With [splitting], code shared by entries becomes chunks
      emitted once. [modules] are served from memory like entries (rendered templates) but are not
      entry points. *)
end

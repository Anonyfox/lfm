(** The C boundary every engine module shares (section 10): the entry points, the answers they
    return (still in the engine's memory), framed messages both ways, and strict decoding of their
    JSON headers. Only this library's engine modules use it. *)

external rs_version : unit -> string = "lfm_native_rs_version"
(** The Rust archive's key: it changes with every source and toolchain that decides its output. *)

external go_version : unit -> string = "lfm_native_go_version"
(** Go's version and esbuild's, on two lines. *)

type request
(** Made by {!Frame.encode}. *)

type answer
(** An engine's answer, still in its memory: read through {!Frame.of_answer}, given back with
    [answer_release] or, failing that, by the GC. *)

external css_bundle : request -> answer = "lfm_native_css_bundle"
external js_bundle : request -> answer = "lfm_native_js_bundle"
external image_probe : request -> answer = "lfm_native_image_probe"
external image_encode : request -> answer = "lfm_native_image_encode"
external html5_parse : request -> answer = "lfm_native_html5_parse"
external style_compute : request -> answer = "lfm_native_style_compute"
external frames_render : request -> answer = "lfm_native_frames_render"
external pdf_print : request -> answer = "lfm_native_pdf_print"
external pdf_pages : request -> answer = "lfm_native_pdf_pages"
external script_settle : request -> answer = "lfm_native_script_settle"
external regex_scan : request -> answer = "lfm_native_regex_scan"
external predict_measure : request -> answer = "lfm_native_predict_measure"
external recalc_run : request -> answer = "lfm_native_recalc_run"
external xsd_check : request -> answer = "lfm_native_xsd_check"
external xsd_prepare : request -> answer = "lfm_native_xsd_prepare"
external fetch_get : request -> answer = "lfm_native_fetch_get"
external math_render : request -> answer = "lfm_native_math_render"
external bib_parse : request -> answer = "lfm_native_bib_parse"
external bib_format : request -> answer = "lfm_native_bib_format"
external deflate_compress : request -> answer = "lfm_native_deflate_compress"
external watch_start : request -> answer = "lfm_native_watch_start"
external watch_next : request -> answer = "lfm_native_watch_next"
external watch_stop : request -> answer = "lfm_native_watch_stop"

external answer_release : answer -> unit = "lfm_native_answer_release"
[@@noalloc]
(** Gives an answer's memory back now rather than at the next collection. *)

type problem = { message : string; file : string; line : int; column : int }
(** A problem an engine found in the author's code, at their file when it knows one ([line] 0: no
    position). *)

exception Malformed of string
(** An answer that does not have the promised shape. Raised by the readers below inside {!call},
    which turns it into an [Error]. *)

val malformed : string -> 'a
val opt : string -> Lfm_base.Json.t -> Lfm_base.Json.t option
val req : string -> Lfm_base.Json.t -> Lfm_base.Json.t
val str : string -> Lfm_base.Json.t -> string
val int : string -> Lfm_base.Json.t -> int
val bool : string -> Lfm_base.Json.t -> bool

val list : string -> Lfm_base.Json.t -> Lfm_base.Json.t list
(** A list field; [null] or absent is the empty list (Go writes a nil slice as [null]). *)

val opt_str : string -> Lfm_base.Json.t -> string option

val problems : string -> Lfm_base.Json.t -> problem list
(** A list of problems; every engine sends all four fields. *)

(** Framed messages (native/rust/src/util.rs): an 8-byte little-endian header length, a JSON header,
    then a blob area. Code travels as raw bytes in the blob area, named in the header as
    [[offset, length]] in fields ending in [_blob]; it is never escaped into JSON. *)
module Frame : sig
  type writer
  (** The blobs of a request in the making. *)

  val writer : unit -> writer

  val blob : writer -> string -> Lfm_base.Json.t
  (** Places a blob in the writer and answers its [[offset, length]]. *)

  val encode : writer -> Lfm_base.Json.t -> request
  (** The request: header and blobs, copied once, into the engine's memory, when it is called. *)

  type src = { length : int; sub : int -> int -> string }
  (** Bytes a frame is read from. *)

  val of_answer : answer -> src

  val decode :
    src -> (Lfm_base.Json.t * (Lfm_base.Json.t -> string -> string), string) Stdlib.result
  (** The header, and a reader of the blobs it names (by field); every bound checked. *)
end

val call :
  string ->
  (request -> answer) ->
  request ->
  (Lfm_base.Json.t -> (Lfm_base.Json.t -> string -> string) -> 'a) ->
  ('a, string) Stdlib.result
(** One engine call; its answer is given back as soon as it is decoded. *)

val paired : string -> 'a list -> 'b list -> ('a * 'b) list
(** Answers with their requests by position; a different count is {!Malformed}. *)

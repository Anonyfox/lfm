(** The C boundary every engine module shares (section 10): the entry points, the answers they
    return (still in the engine's memory), framed messages both ways, and strict decoding of their
    JSON headers. Only this library's engine modules use it. *)

external rs_version : unit -> string = "lfm_native_rs_version"
(** The Rust archive's key: it changes with every source and toolchain that decides its output. *)

external go_version : unit -> string = "lfm_native_go_version"
(** Go's version and esbuild's, on two lines. *)

type answer
(** An engine's answer, still in its memory: read through {!Frame.of_answer}, given back with
    [answer_release] or, failing that, by the GC. *)

external css_bundle : string -> answer = "lfm_native_css_bundle"
external js_bundle : string -> answer = "lfm_native_js_bundle"
external image_probe : string -> answer = "lfm_native_image_probe"
external image_encode : string -> answer = "lfm_native_image_encode"
external html5_parse : string -> answer = "lfm_native_html5_parse"
external style_compute : string -> answer = "lfm_native_style_compute"
external frames_render : string -> answer = "lfm_native_frames_render"
external pdf_print : string -> answer = "lfm_native_pdf_print"
external pdf_pages : string -> answer = "lfm_native_pdf_pages"
external script_settle : string -> answer = "lfm_native_script_settle"
external regex_scan : string -> answer = "lfm_native_regex_scan"
external predict_measure : string -> answer = "lfm_native_predict_measure"
external recalc_run : string -> answer = "lfm_native_recalc_run"
external xsd_check : string -> answer = "lfm_native_xsd_check"
external xsd_prepare : string -> answer = "lfm_native_xsd_prepare"
external fetch_get : string -> answer = "lfm_native_fetch_get"
external math_render : string -> answer = "lfm_native_math_render"
external bib_parse : string -> answer = "lfm_native_bib_parse"
external bib_format : string -> answer = "lfm_native_bib_format"
external deflate_compress : string -> answer = "lfm_native_deflate_compress"
external watch_start : string -> answer = "lfm_native_watch_start"
external watch_next : string -> answer = "lfm_native_watch_next"
external watch_stop : string -> answer = "lfm_native_watch_stop"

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
  val writer : ?size:int -> unit -> Buffer.t
  (** [size]: the blob bytes to come, when known, so the buffer is filled without growing. *)

  val blob : Buffer.t -> string -> Lfm_base.Json.t
  (** Places a blob in the writer and answers its [[offset, length]]. *)

  val encode : Buffer.t -> Lfm_base.Json.t -> string
  (** The request: header and blobs, copied once. *)

  type src = { length : int; sub : int -> int -> string }
  (** Bytes a frame is read from. *)

  val of_answer : answer -> src

  val decode :
    src -> (Lfm_base.Json.t * (Lfm_base.Json.t -> string -> string), string) Stdlib.result
  (** The header, and a reader of the blobs it names (by field); every bound checked. *)
end

val call :
  string ->
  (string -> answer) ->
  string ->
  (Lfm_base.Json.t -> (Lfm_base.Json.t -> string -> string) -> 'a) ->
  ('a, string) Stdlib.result
(** One engine call; its answer is given back as soon as it is decoded. *)

val paired : string -> 'a list -> 'b list -> ('a * 'b) list
(** Answers with their requests by position; a different count is {!Malformed}. *)

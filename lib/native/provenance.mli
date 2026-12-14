(** Where an image says it comes from (rewrite/defaults.md 3), read from its metadata without
    decoding a pixel: a C2PA manifest (JUMBF in JPEG APP11, PNG [caBX], WebP [C2PA]) or an XMP
    [DigitalSourceType] (JPEG APP1, PNG [iTXt] [XML:com.adobe.xmp], WebP [XMP ]) naming
    [trainedAlgorithmicMedia] or [compositeWithTrainedAlgorithmicMedia]; a generator's signature
    (the [parameters] text Stable Diffusion tools write into a PNG, ComfyUI's and InvokeAI's
    workflow texts, a [Software] or [CreatorTool] naming DALL-E, Midjourney, Firefly, Imagen,
    Ideogram, Flux and the like). A digital source type of a capture (camera, film, scan) says
    photo. Anything else, GIF and SVG included, is unknown. Only the metadata segments are read:
    chunk and segment headers are walked, image data is skipped. *)

type t =
  | Photo  (** A digital source type says it was captured. *)
  | Generated of string  (** What said so: ["C2PA manifest: trainedAlgorithmicMedia"]. *)
  | Unknown

val read : size:int -> (int -> int -> string) -> t
(** [read ~size at]: the image of [size] bytes, where [at pos len] gives the bytes from [pos], at
    most [len] of them (fewer at the end). Total: malformed or cut input is [Unknown] or what was
    read before the damage. *)

val of_string : string -> t

val of_file : string -> t
(** [Unknown] when the file cannot be read. *)

val of_data_url : string -> t
(** An image inlined as a base64 [data:] URL; [Unknown] for any other. *)

val to_string : t -> string
(** ["photo"], ["generated:<what>"], ["unknown"]: one line, no tabs, as an index stores it. *)

val parse : string -> t option
(** {!to_string} back. *)

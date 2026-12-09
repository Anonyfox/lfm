(** [lfm tools icons] (rewrite/tools.md): every favicon from one logo, drawn as [lfm compile] draws
    a site's set ({!Lfm_compile.Icons}): [favicon.ico] (32 px), the apple-touch icon (180 px, opaque
    on white), manifest icons at 192 and 512 px and a maskable one padded to 70 %, [icon.svg] for an
    SVG source, and [manifest.webmanifest]; the [<head>] tags on stdout. *)

val run : ?name:string -> out:string -> string -> Tool.t
(** [name]: the site's name in the manifest (default: the logo's file name). A raster source smaller
    than 512 px is a [tools.image] error. *)

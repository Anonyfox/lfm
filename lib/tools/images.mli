(** [lfm tools images] (rewrite/tools.md): responsive WebP variants made as [lfm compile] makes them
    ({!Lfm_compile.Media_plan.fixed_widths}, {!Lfm_compile.Media_plan.fluid_widths}), written into
    [out], and an [<img>] tag per image on stdout. *)

val run : ?width:int -> ?sizes:string -> out:string -> string list -> Tool.t
(** [width]: the image shows at that many CSS px (1x and 2x); otherwise it is fluid, with [sizes]
    (default [100vw]) in its tag. Inputs are image files or folders of them; a folder's images keep
    their subfolders under [out]. SVG and animated images are left as they are, and said so. *)

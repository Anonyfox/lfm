(** The paper's rules (rewrite/paper.md 9). Errors: config, source, references, fonts, structure,
    figures. Warnings: concept, faces, length, figure-resolution, writing, layout, design. *)

val config : Lfm_base.Rule.t
val concept : Lfm_base.Rule.t
val source : Lfm_base.Rule.t
val references : Lfm_base.Rule.t
val fonts : Lfm_base.Rule.t
val faces : Lfm_base.Rule.t
val structure : Lfm_base.Rule.t
val length : Lfm_base.Rule.t
val figures : Lfm_base.Rule.t
val figure_resolution : Lfm_base.Rule.t
val writing : Lfm_base.Rule.t
val layout : Lfm_base.Rule.t
val design : Lfm_base.Rule.t

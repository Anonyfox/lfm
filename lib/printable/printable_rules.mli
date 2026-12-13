(** The rules a printable reports (rewrite/printable.md 6). Template problems keep the template
    rules; config problems [config.invalid]. *)

val config : Lfm_base.Rule.t
val data : Lfm_base.Rule.t
val pages : Lfm_base.Rule.t
val refs : Lfm_base.Rule.t
val art : Lfm_base.Rule.t
val overflow : Lfm_base.Rule.t
val safe_margin : Lfm_base.Rule.t
val text_size : Lfm_base.Rule.t
val lines : Lfm_base.Rule.t
val files : Lfm_base.Rule.t
val fonts : Lfm_base.Rule.t
val resolution : Lfm_base.Rule.t
val sharpness : Lfm_base.Rule.t
val contrast : Lfm_base.Rule.t
val look : Lfm_base.Rule.t
val space : Lfm_base.Rule.t
val unsupported : Lfm_base.Rule.t
val broken_words : Lfm_base.Rule.t
val cut_pages : Lfm_base.Rule.t
val page_counts : Lfm_base.Rule.t
val markup : Lfm_base.Rule.t
val proof : Lfm_base.Rule.t

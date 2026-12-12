(** The harness adapters (section 8): Claude Code, Codex, Gemini CLI, Cline, Cursor and Mistral
    Vibe. The hook runs after edit tools and shell commands; Claude Code and Codex also get the gate
    at the end of a turn. *)

val all : Harness.t list
val find : string -> Harness.t option

val active : unit -> Harness.t list
(** What [lfm agent attach] hooks: the harness we run inside, else every harness on this machine. *)

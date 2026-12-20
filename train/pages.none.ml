(* What train/pages.exe is where chatoyant, the LLM SDK its real code (train/pages.llm.ml) needs, is
   not installed: it is pinned on the machines that run it and published nowhere. *)

let () =
  prerr_endline
    "train/pages.exe needs the chatoyant library (opam pin it), which this build did not find";
  exit 2

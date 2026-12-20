(* What train/generate.exe is where chatoyant, the LLM SDK its real code (train/generate.llm.ml) needs, is
   not installed: it is pinned on the machines that run it and published nowhere. *)

let () =
  prerr_endline
    "train/generate.exe needs the chatoyant library (opam pin it), which this build did not find";
  exit 2

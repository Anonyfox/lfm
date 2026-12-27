(* Tokens chat assistants leave in pasted answers. ChatGPT: ":contentReference[oaicite:0]{index=0}",
   "turn0search3" between private-use marks, "sandbox:/mnt/data/…" links; Gemini: "[cite_start]",
   "[cite: 12]"; Grok: "grok_card". Several add their own utm_source to the pages they cite. *)
open Lfm_base

let campaigns = [ "chatgpt.com"; "openai"; "copilot.com"; "perplexity"; "gemini"; "claude.ai" ]

let pattern =
  {|\b(?:oaicite|oai_citation|contentreference\[|(?:file)?(?:cite)?turn[0-9]{1,3}(?:search|news|view|image|fetch|file|product)[0-9]{1,3}|grok_card|grok_render_[a-z_]+)|\[cite_start\]|\[cite: ?[0-9]+|sandbox:/mnt/data/|utm_source=(?:|}
  ^ String.concat "|" (List.map (fun c -> Text.replace_all c ~sub:"." ~by:{|\.|}) campaigns)
  ^ ")"

let in_link href =
  let low = String.lowercase_ascii href in
  if String.starts_with ~prefix:"sandbox:/" low then Some href
  else
    List.find_map
      (fun c ->
        let tag = "utm_source=" ^ c in
        match Text.find low tag with
        | Some i ->
            let e = i + String.length tag in
            (* The whole value, or the assistant's domain: "openai", "openai.com". *)
            if e = String.length low || not (Utf8.word_at low e) then
              Some (String.sub href i (String.length tag))
            else None
        | None -> None)
      campaigns

let%test "an assistant's campaign tag and sandbox links, not a site's own campaigns" =
  in_link "https://example.org/a?utm_source=chatgpt.com" = Some "utm_source=chatgpt.com"
  && in_link "https://example.org/a?x=1&utm_source=openai#b" = Some "utm_source=openai"
  && in_link "sandbox:/mnt/data/plan.pdf" = Some "sandbox:/mnt/data/plan.pdf"
  && in_link "https://example.org/a?utm_source=newsletter" = None
  && in_link "https://example.org/a?utm_source=geminis-shop" <> None = false
  && in_link "https://chatgpt.com/share/1" = None

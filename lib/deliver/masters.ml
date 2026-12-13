let note ~app ~ext ~noun ~linked ~total =
  let name = Google.name app in
  if total > 0 && linked = total then
    Printf.sprintf
      "The start guides carry a %s copy link for every one of the %s: keep every master shared as \
       anyone with the link can view, and never edit it after selling, since every later buyer's \
       copy is made from it."
      name noun
  else if linked = 0 then
    Printf.sprintf
      "No %s master is linked yet, so the start guides tell buyers to upload the %s to Google \
       Drive themselves. Make the masters first (README, Decide once) and compile again, or keep \
       the description free of any copy link."
      name ext
  else
    Printf.sprintf
      "Only %d of %d %s have a %s master; the start guides offer a copy link for those alone. Make \
       the missing masters first (README, Decide once) and compile again, or promise no copy link \
       in the description."
      linked total noun name

let decide ~app ~ext ~key ~example =
  let name = Google.name app in
  Printf.sprintf
    "**%s.** Optional: upload each %s to Google Drive, open it with %s, share it as anyone with \
     the link: viewer, and paste its address into %s as \"%s\". The start guide then carries a \
     copy link; never edit a master after selling."
    name ext name key example

let%test "the guides promise only the links that exist" =
  let n linked = note ~app:Docs ~ext:".docx" ~noun:"documents" ~linked ~total:4 in
  Lfm_base.Text.contains (n 4) "every one of the documents"
  && Lfm_base.Text.contains (n 0) "upload the .docx"
  && Lfm_base.Text.contains (n 2) "Only 2 of 4 documents have a Google Docs master"

open Lfm_base
module L = Lfm_lang.Leak

let cap = 5

let fix (kind : L.kind) =
  match kind with
  | Ai | Made ->
      "Delete it. AI use goes in listing.md's AI section, for the shops' own questions; the \
       product never says how it was made."
  | Hedge | Invented -> "Delete it and say what the product does."
  | Draft -> "Delete it: it was left from writing the product."

let finding ?(fix = fix) ~at ~what (h : L.hit) =
  Rule.report Deliver_rules.meta ~at
    (Printf.sprintf "%s %s: %s" what (L.message h.kind) (Text.quote h.sentence))
    ~fix:(fix h.kind)

let hits ?fix ~file ~what hits =
  List.filteri (fun i _ -> i < cap) hits
  |> List.map (fun (h : L.hit) -> finding ?fix ~at:(Diagnostic.file ~line:h.line file) ~what h)

(* A product's own texts: each one a paragraph of one text, scanned once, each hit mapped back to
   where its text came from, one per text. *)
let findings ~lang ?(about_ai = false) ~what items =
  let items = Array.of_list (List.filter (fun (_, t) -> String.trim t <> "") items) in
  let b = Buffer.create 4096 in
  Array.iteri
    (fun k (_, t) ->
      if k > 0 then Buffer.add_string b "\n\n";
      Buffer.add_string b (String.map (fun c -> if c = '\n' || c = '\r' then ' ' else c) t))
    items;
  let seen = Hashtbl.create 8 in
  L.scan ~lang ~fiction:false ~ai:about_ai ~hedges:true (Buffer.contents b)
  |> List.filter_map (fun (h : L.hit) ->
      (* Text k sits on line 2k + 1. *)
      let k = (h.line - 1) / 2 in
      if k >= Array.length items || Hashtbl.mem seen k then None
      else (
        Hashtbl.replace seen k ();
        Some (finding ~at:(fst items.(k)) ~what h)))
  |> List.filteri (fun i _ -> i < cap)

let%test "each text is judged alone and reported where it came from" =
  let at s = Diagnostic.file s in
  let found =
    findings ~lang:"en" ~what:"The workbook"
      [
        (at "a", "Income");
        (at "b", "Built with ChatGPT.\nIt sums the bills.");
        (at "c", "This is not financial advice.");
        (at "d", "Rent");
      ]
  in
  List.map
    (fun (d : Diagnostic.t) -> Option.map (fun (l : Diagnostic.location) -> l.file) d.location)
    found
  = [ Some "b"; Some "c" ]
  && findings ~lang:"en" ~about_ai:true ~what:"x" [ (at "a", "Track your ChatGPT spend.") ] = []

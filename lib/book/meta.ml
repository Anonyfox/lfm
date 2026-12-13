open Lfm_base
module L = Lfm_lang.Leak

(* book.meta: the shared leak scan ({!Lfm_lang.Leak}) on what a book's reader meets. *)

let about_ai ~lang (plan : Plan.t) =
  L.names_ai ~lang
    (String.concat "\n"
       (Option.value (List.assoc_opt "Promise" plan.sections) ~default:""
        :: List.map (fun (n, r) -> n ^ " " ^ r) plan.cast
       @ List.map (fun (f, v, _) -> f ^ " " ^ v) plan.canon))

let fix = function
  | L.Ai ->
      "Delete it. The book names AI only when AI is its subject in the concept's Promise, Cast or \
       Canon; how the book was made goes in listing.md's AI section, for the stores."
  | Made -> "Delete it. How the book was made goes in listing.md's AI section, for the stores only."
  | Hedge | Invented ->
      "Delete it and state what holds. A disclaimer the subject truly needs goes in Notice: in the \
       concept's Book section, printed on the copyright page at the back."
  | Draft -> "Delete it: it was left from writing the book."

let findings ~file ~what hits =
  List.filteri (fun i _ -> i < 3) hits
  |> List.map (fun (h : L.hit) ->
      Rule.at Book_rules.meta file ~line:h.line
        (Printf.sprintf "%s %s: %s" what (L.message h.kind) (Text.quote h.sentence))
        ~fix:(fix h.kind))

let%test "AI in the Promise makes it the book's subject" =
  let empty = fst (Plan.parse ~file:"concept.md" "") in
  let plan = { empty with sections = [ ("Promise", "How small offices use AI well.") ] } in
  about_ai ~lang:"en" plan && not (about_ai ~lang:"en" empty)

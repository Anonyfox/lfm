(* Text left standing in for content. The copy rules build their patterns from these lists, the
   checkout rule reads links with them, template and deck samples, a paper's front matter and the
   book's leak check read text with them. *)

let filler = [ "lorem ipsum"; "dolor sit amet" ]

let names =
  [
    "john doe";
    "jane doe";
    "max mustermann";
    "erika mustermann";
    "acme";
    "123 main st";
    "foo bar";
    "test@test";
  ]

let here =
  List.concat_map
    (fun n -> [ "your " ^ n ^ " here"; "your " ^ n ^ " goes here" ])
    [ "headline"; "tagline"; "title"; "text"; "copy"; "name"; "company"; "product"; "description";
      "logo" ]
[@@ocamlformat "disable"]

let phrases ~names:with_names = filler @ here @ if with_names then names else []

let find ~names s =
  (* ASCII lowercasing keeps every offset; the phrases are ASCII. *)
  let low = String.lowercase_ascii s in
  List.fold_left
    (fun best p ->
      match Lfm_base.Utf8.find_word low p with
      | Some i when match best with Some (j, _) -> i < j | None -> true -> Some (i, p)
      | _ -> best)
    None (phrases ~names)
  |> Option.map (fun (i, p) -> String.sub s i (String.length p))

let unfinished = [ "todo"; "tbd"; "fixme" ]
let bracketed = [ "insert"; "add"; "your"; "placeholder"; "todo"; "tbd" ]
let in_links = [ "replace"; "todo"; "xxx"; "placeholder"; "changeme"; "your_" ]

(* A word right after a "[": the bracketed words, as whole words. *)
let opens_stand_in low i =
  List.exists
    (fun w ->
      let e = i + 1 + String.length w in
      Lfm_base.Text.at low (i + 1) w && not (Lfm_base.Utf8.word_at low e))
    bracketed

let marked low =
  Lfm_base.Text.contains low "{{"
  ||
  let rec from k =
    match String.index_from_opt low k '[' with
    | None -> false
    | Some i -> opens_stand_in low i || from (i + 1)
  in
  from 0

let email e =
  let l = String.lowercase_ascii (String.trim e) in
  Lfm_base.Href.reserved_email l
  ||
  match String.rindex_opt l '@' with
  | None -> false
  | Some k ->
      let domain = String.sub l (k + 1) (String.length l - k - 1) in
      List.mem (String.sub l 0 k)
        [ "test"; "example"; "foo"; "user"; "name"; "noreply"; "no-reply"; "nobody"; "email" ]
      || List.mem "example" (String.split_on_char '.' domain)

let%test "a bracketed stand-in is a whole word after the bracket; a template's braces count" =
  marked "call [insert number] before noon."
  && marked "[todo]" && marked "hello {{ name }}" && marked "[your name"
  && (not (marked "see [address] and [additional notes]"))
  && (not (marked "a [link](x)"))
  && not (marked "")

let%test "the first stand-in as written, whole words only; names only where asked" =
  find ~names:true "Call John Doe at Acme today" = Some "John Doe"
  && find ~names:false "Call John Doe at Acme today" = None
  && find ~names:false "Your Headline Goes Here" = Some "Your Headline Goes Here"
  && find ~names:true "Lorem ipsum dolor" = Some "Lorem ipsum"
  && find ~names:true "Acmeville and the acmes" = None
  && find ~names:true "Maria Keller, Lindenweg 4, Bremen" = None

let%test "stand-in addresses: reserved domains, example domains, documentation local parts" =
  email "ann@example.invalid" && email "Ann@Example.de" && email "test@uni-kiel.de"
  && not (email "ann.smith@uni-kiel.de")

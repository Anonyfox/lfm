let ops = [ ">="; "<="; "<>"; "="; ">"; "<" ]

let split s =
  match List.find_opt (fun o -> String.starts_with ~prefix:o s) ops with
  | Some o -> (o, String.sub s (String.length o) (String.length s - String.length o))
  | None -> ("=", s)

(* ASCII, the common case, needs no folded copy. *)
let ascii s = String.for_all (fun c -> Char.code c < 0x80) s

let same_text t s key =
  if ascii t && ascii s then String.equal (String.lowercase_ascii t) (String.lowercase_ascii s)
  else Value.fold t = key

let compile (v : Value.t) : Value.t -> bool =
  match v with
  | Text whole -> (
      let op, s = split whole in
      match if s = "" then None else Value.number_of_text s with
      | Some n -> (
          fun x ->
            match x with
            | Number x -> (
                match op with
                | "=" -> x = n
                | "<>" -> x <> n
                | ">" -> x > n
                | "<" -> x < n
                | ">=" -> x >= n
                | _ -> x <= n)
            | _ -> op = "<>")
      | None -> (
          match String.uppercase_ascii s with
          | ("TRUE" | "FALSE") as b ->
              let want = b = "TRUE" in
              fun x ->
                let eq = match x with Logical l -> l = want | _ -> false in
                if op = "<>" then not eq else eq
          | _ -> (
              match op with
              | "=" | "<>" -> (
                  let matches =
                    if s = "" then fun t -> t = ""
                    else if Wildcard.has_wildcards s then Wildcard.matches (Wildcard.compile s)
                    else
                      let key = Value.fold s in
                      fun t -> same_text t s key
                  in
                  let test t = if op = "<>" then not (matches t) else matches t in
                  fun x -> match x with Blank -> test "" | Text t -> test t | _ -> op = "<>")
              | _ -> (
                  let key = Value.fold s in
                  fun x ->
                    match x with
                    | Text t -> (
                        let c = String.compare (Value.fold t) key in
                        match op with ">" -> c > 0 | "<" -> c < 0 | ">=" -> c >= 0 | _ -> c <= 0)
                    | _ -> false))))
  | v -> fun x -> x <> Blank && Value.compare x v = 0

let text_key (v : Value.t) =
  match v with
  | Text t ->
      (* The same prefixes [split] strips: any < or > is a comparison. *)
      if String.starts_with ~prefix:"<" t || String.starts_with ~prefix:">" t then None
      else
        let s =
          if String.starts_with ~prefix:"=" t then String.sub t 1 (String.length t - 1) else t
        in
        if Wildcard.has_wildcards s then None
        else if s <> "" && Value.number_of_text s <> None then None
        else
          let b = String.uppercase_ascii s in
          if b = "TRUE" || b = "FALSE" then None else Some (Value.fold s)
  | _ -> None

let%test "criteria: numbers, text, wildcards, logicals, blanks" =
  let t c x = compile (Text c) x in
  t ">=100" (Number 100.)
  && (not (t ">=100" (Text "200")))
  && t "<>5" (Text "x") && t "Food" (Text "fOOd") && t "=" Blank && t "" (Text "")
  && (not (t "" (Number 0.)))
  && t "<>" (Number 1.)
  && (not (t "<>" Blank))
  && t "Fo*" (Text "food") && t "<>Rent" Blank && t ">E" (Text "Food")
  && (not (t ">E" (Number 5.)))
  && t "TRUE" (Logical true) && t "<>true" (Number 1.) && compile (Number 0.) (Number 0.)
  && (not (compile (Number 0.) Blank))
  && compile (Text "-800") (Number (-800.))

let%test "text keys: exact texts only" =
  text_key (Text "Rent") = Some "rent"
  && text_key (Text "=Rent") = Some "rent"
  && text_key (Text "") = Some ""
  && List.for_all
       (fun s -> text_key (Text s) = None)
       [ "<>Rent"; ">a"; "Fo*"; "12"; "=12"; "true"; "a?" ]
  && text_key (Number 1.) = None

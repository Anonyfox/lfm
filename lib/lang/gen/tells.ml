(* The vocabulary lives in data/tells/<lang>.txt, in sections; see en.txt for what each holds. *)

type t = {
  habits : string list;
  marked : string list;
  stock : string list;
  tells : string list;
  repeated : string list;
  unsourced : string list;
}

let parse text =
  let empty = { habits = []; marked = []; stock = []; tells = []; repeated = []; unsourced = [] } in
  let t, _ =
    List.fold_left
      (fun (t, section) line ->
        let l = String.trim line in
        if l = "" || l.[0] = '#' then (t, section)
        else if l.[0] = '[' then (t, String.sub l 1 (String.length l - 2))
        else
          let marked, l =
            match Lfm_base.Text.drop_prefix ~prefix:"! " l with
            | Some e -> (true, e)
            | None -> (false, l)
          in
          ( (match section with
            | "habits" ->
                {
                  t with
                  habits = l :: t.habits;
                  marked = (if marked then l :: t.marked else t.marked);
                }
            | "stock" -> { t with stock = l :: t.stock }
            | "tells" -> { t with tells = l :: t.tells }
            | "repeated" -> { t with repeated = l :: t.repeated }
            | "unsourced" -> { t with unsourced = l :: t.unsourced }
            | s -> invalid_arg ("Tells: no section [" ^ s ^ "]")),
            section ))
      (empty, "") (String.split_on_char '\n' text)
  in
  {
    habits = List.rev t.habits;
    marked = List.rev t.marked;
    stock = List.rev t.stock;
    tells = List.rev t.tells;
    repeated = List.rev t.repeated;
    unsourced = List.rev t.unsourced;
  }

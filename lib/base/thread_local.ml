(* A system thread doing a compile and the event loop can share a domain.
   Only threads inside the scope get an entry. Each domain owns its table. *)
type 'a t = (int, 'a) Hashtbl.t Domain.DLS.key

let create () = Domain.DLS.new_key (fun () -> Hashtbl.create 1)
let id () = Thread.id (Thread.self ())
let get t = Hashtbl.find_opt (Domain.DLS.get t) (id ())

let with_value t value f =
  let table = Domain.DLS.get t and key = id () in
  let before = Hashtbl.find_opt table key in
  let put = function None -> Hashtbl.remove table key | Some v -> Hashtbl.replace table key v in
  put value;
  Fun.protect ~finally:(fun () -> put before) f

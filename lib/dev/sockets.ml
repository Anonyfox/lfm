(* Darwin poll rejects arrays longer than OPEN_MAX even when the descriptor
   limit is higher. Eio_posix indexes that array by fd, and kqueue can open
   tens of thousands of files. Reserve descriptors before installing the watch.
   Keep the reservations across saves, when kqueue also opens new files. *)
external poll_limit : unit -> int = "lfm_poll_limit"
external number : Unix.file_descr -> int = "%identity"

let limit = poll_limit ()
let pollable fd = limit = 0 || number fd < limit

type t = { spare : Unix.file_descr; slots : Unix.file_descr Eio.Stream.t }

let reserve ~sw =
  let keep fd =
    Eio.Switch.on_release sw (fun () -> Unix.close fd);
    fd
  in
  let spare = keep (Unix.openfile "/dev/null" [ O_RDONLY; O_CLOEXEC ] 0) in
  let count = min 128 (limit / 2) in
  let slots = Eio.Stream.create count in
  if limit > 0 then
    for _ = 1 to count do
      Eio.Stream.add slots (keep (Unix.dup ~cloexec:true spare))
    done;
  { spare; slots }

let with_fd t fd use =
  if pollable fd then use fd
  else
    let low = Eio.Stream.take t.slots in
    Fun.protect ~finally:(fun () ->
        Unix.dup2 ~cloexec:true t.spare low;
        Eio.Stream.add t.slots low)
    @@ fun () ->
    Unix.dup2 ~cloexec:true fd low;
    use low

let serve t listening handle =
  Eio.Net.run_server listening ~on_error:ignore (fun flow _ ->
      Eio_unix.Fd.use_exn "client" (Eio_unix.Net.fd flow) @@ fun fd ->
      if pollable fd then handle flow
      else
        with_fd t fd @@ fun low ->
        Eio.Switch.run @@ fun sw ->
        handle (Eio_unix.Net.import_socket_stream ~sw ~close_unix:false low))

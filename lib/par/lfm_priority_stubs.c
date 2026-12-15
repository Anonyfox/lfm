#include <caml/mlvalues.h>
#ifdef __APPLE__
#include <pthread/qos.h>
#else
#include <unistd.h>
#endif

CAMLprim value lfm_background(value low) {
#ifdef __APPLE__
  pthread_set_qos_class_self_np(Bool_val(low) ? QOS_CLASS_UTILITY : QOS_CLASS_DEFAULT, 0);
  return Val_true;
#else
  /* Without CAP_SYS_NICE this is irreversible. Only lower dedicated workers. */
  if (Bool_val(low)) (void)nice(5);
  return Val_false;
#endif
}

/* One entry point. Leave stdin to the CLI except on an installed tool hook. */
#include <caml/callback.h>
#include <string.h>
#include <unistd.h>

extern _Bool lfm_hook_outside(void);

int main(int argc, char **argv) {
  if ((argc == 5 || (argc == 6 && !strcmp(argv[5], "--pre"))) &&
      !strcmp(argv[1], "agent") && !strcmp(argv[2], "hook") &&
      !strcmp(argv[3], "--harness") && strcmp(argv[4], "cline") &&
      !isatty(STDIN_FILENO) && lfm_hook_outside())
    _exit(0);
  caml_main(argv);
  return 0;
}

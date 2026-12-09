#ifndef DISTRIBUTOR_FLUTTER_STARTUP_H_
#define DISTRIBUTOR_FLUTTER_STARTUP_H_

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct distributor_startup_state_t {
  uint8_t auto_hook_ran;
  uint8_t is_first_run;
  uint8_t is_restarted;
  uint8_t auto_apply_disabled;
  char first_run_version[128];
  char restarted_version[128];
} distributor_startup_state_t;

typedef void (*distributor_dart_log_listener_t)(char* owned_level,
                                                char* owned_message);

void distributor_flutter_startup_keepalive(void);

void distributor_flutter_get_startup_state(
    distributor_startup_state_t* out_state);

uint8_t distributor_flutter_set_log_listener(
    distributor_dart_log_listener_t listener, uint8_t replay_buffered);

void distributor_flutter_free_string(char* str);

#ifdef __cplusplus
}
#endif

#endif  // DISTRIBUTOR_FLUTTER_STARTUP_H_

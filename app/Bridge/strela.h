// C interface of the Rust core (crates/core/src/ffi.rs).
// All strings are NUL-terminated UTF-8 JSON. Returned strings are owned by the
// caller and must be released with strela_free.
#ifndef STRELA_H
#define STRELA_H

char *strela_start(const char *config_json);
char *strela_call(const char *request_json);
void strela_free(char *s);

#endif

#include <moonbit.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <time.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>

// Returns (cols << 32) | rows via TIOCGWINSZ, or -1 on error.
int64_t dnf_tui_get_winsize(void) {
  struct winsize ws;
  if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0 && ws.ws_col > 0 && ws.ws_row > 0) {
    return ((int64_t)ws.ws_col << 32) | (int64_t)ws.ws_row;
  }
  if (ioctl(STDIN_FILENO, TIOCGWINSZ, &ws) == 0 && ws.ws_col > 0 && ws.ws_row > 0) {
    return ((int64_t)ws.ws_col << 32) | (int64_t)ws.ws_row;
  }
  return -1;
}

int64_t dnf_tui_now_unix_secs(void) {
  return (int64_t)time(NULL);
}

// Formats unix seconds as "YYYY-MM-DD" in local time (or UTC if localtime_r fails).
// Returns UTF-8 Bytes.
moonbit_bytes_t dnf_tui_format_date(int64_t secs) {
  time_t t = (time_t)secs;
  struct tm tm_buf;
  struct tm *tm_ptr = localtime_r(&t, &tm_buf);
  if (tm_ptr == NULL) {
    tm_ptr = gmtime_r(&t, &tm_buf);
  }
  char out[16];
  if (tm_ptr == NULL || strftime(out, sizeof(out), "%Y-%m-%d", tm_ptr) == 0) {
    out[0] = '?';
    out[1] = '\0';
  }
  size_t len = strlen(out);
  moonbit_bytes_t bytes = moonbit_make_bytes((int32_t)len, 0);
  memcpy(bytes, out, len);
  return bytes;
}

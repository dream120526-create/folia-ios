#ifndef FOLIA_SPOTIFY_H
#define FOLIA_SPOTIFY_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Folia iOS — librespot C ABI bridge.
 *
 * The bridge connects to Spotify over the librespot Connect protocol using an
 * OAuth access token, resolves a track's encrypted audio file (CDN URL + AES-128
 * key), and returns the result as JSON. Downloading and decrypting the audio
 * stream stay on the host (Swift) side.
 *
 * Threading: all entry points serialize through an internal mutex. The bridge
 * owns one tokio runtime; callers may invoke the API from any thread.
 */

/*
 * folia_sp_init return codes:
 *   0   success
 *  -1   invalid argument (null / empty token)
 *  -2   connection to Spotify failed
 *  -3   resolve failed after one reconnect attempt
 *  -4   resolve timed out (30 s)
 *  -5   internal bridge error
 */

/*
 * Initialize (or re-initialize) the librespot session with an OAuth access
 * token. Calling again while a session exists closes the old session first.
 *
 * Returns 0 on success; a negative code on failure.
 */
int32_t folia_sp_init(const char *oauth_token);

/*
 * Resolve a track's encrypted audio file.
 *
 * track_id : 22-char base62 Spotify track ID.
 * quality  : 0 = 160 kbps, 1 = 320 kbps.
 *
 * Returns a NUL-terminated JSON string owned by the bridge; release it with
 * folia_sp_free.
 *
 * Success payload:
 *   {"url":"<cdn-url>","key":"<32-hex-aes-key>","size":<bytes>}
 * Failure payload:
 *   {"error":"<message>"}
 */
char *folia_sp_resolve(const char *track_id, int32_t quality);

/*
 * Release a string previously returned by folia_sp_resolve.
 * Passing NULL is a no-op.
 */
void folia_sp_free(char *s);

/*
 * Shut down the active session and release bridge resources.
 * A later folia_sp_init starts a fresh session.
 */
void folia_sp_shutdown(void);

#ifdef __cplusplus
}
#endif

#endif /* FOLIA_SPOTIFY_H */

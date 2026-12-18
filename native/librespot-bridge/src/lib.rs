//! Folia iOS librespot C ABI bridge.
//!
//! Connects to Spotify over the librespot Connect protocol with an OAuth access
//! token and resolves a track's encrypted audio file: CDN URL + AES-128 key.
//! Download/decrypt stay on the host (Swift) side; this crate exposes only the
//! resolution calls through a C ABI.

use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_int32};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use futures_util::StreamExt;
use hyper::header::CONTENT_RANGE;
use librespot_core::authentication::Credentials;
use librespot_core::cdn_url::CdnUrl;
use librespot_core::{Error, Session, SessionConfig, SpotifyId, SpotifyUri};
use librespot_metadata::audio::AudioFileFormat;
use librespot_metadata::{Metadata, Track};

/// Public, upstream Folia desktop client identifier (librespot keymaster
/// client id), read from the upstream `signIn.cjs`. This is a non-secret
/// constant; it is not an OAuth secret.
const UPSTREAM_PUBLIC_CLIENT_ID: &str = "65b708073fc0480ea92a077233ca87bd";

/// Per-track resolve timeout, aligned with the 30 s ceiling expected by the host.
const RESOLVE_TIMEOUT: Duration = Duration::from_secs(30);

/* folia_sp_init return codes (mirrored in folia_spotify.h). */
const ERR_INVALID_ARG: c_int32 = -1;
const ERR_CONNECT: c_int32 = -2;
#[allow(dead_code)]
const ERR_RESOLVE: c_int32 = -3;
#[allow(dead_code)]
const ERR_TIMEOUT: c_int32 = -4;
const ERR_INTERNAL: c_int32 = -5;

struct Bridge {
    runtime: Option<Arc<tokio::runtime::Runtime>>,
    session: Option<Session>,
    token: Option<String>,
}

static STATE: Mutex<Bridge> = Mutex::new(Bridge {
    runtime: None,
    session: None,
    token: None,
});

/// Build and connect a fresh [`Session`]. Must be driven inside the tokio
/// runtime (the session grabs `Handle::current()` on construction).
async fn connect_session(token: &str) -> Result<Session, Error> {
    let config = SessionConfig {
        client_id: UPSTREAM_PUBLIC_CLIENT_ID.to_owned(),
        ..Default::default()
    };
    let session = Session::new(config, None);
    let credentials = Credentials::with_access_token(token);
    session.connect(credentials, false).await?;
    Ok(session)
}

#[no_mangle]
pub extern "C" fn folia_sp_init(oauth_token: *const c_char) -> c_int32 {
    let token = match unsafe { CStr::from_ptr(oauth_token) }.to_str() {
        Ok(t) if !t.is_empty() => t.to_owned(),
        _ => return ERR_INVALID_ARG,
    };

    let mut guard = match STATE.lock() {
        Ok(g) => g,
        Err(_) => return ERR_INTERNAL,
    };

    // Re-init closes the previous session first.
    if let Some(old) = guard.session.take() {
        old.shutdown();
    }

    let runtime = match tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
    {
        Ok(runtime) => Arc::new(runtime),
        Err(_) => return ERR_INTERNAL,
    };

    let session = match runtime.block_on(connect_session(&token)) {
        Ok(session) => session,
        Err(_) => return ERR_CONNECT,
    };

    guard.runtime = Some(runtime);
    guard.session = Some(session);
    guard.token = Some(token);
    0
}

#[no_mangle]
pub extern "C" fn folia_sp_resolve(track_id: *const c_char, quality: c_int32) -> *mut c_char {
    let track_id = match unsafe { CStr::from_ptr(track_id) }.to_str() {
        Ok(t) if t.len() == 22 => t.to_owned(),
        _ => return json_error("invalid track id"),
    };

    let (runtime, session, token) = match STATE.lock() {
        Ok(mut guard) => {
            let Some(runtime) = guard.runtime.clone() else {
                return json_error("not initialized");
            };
            let Some(session) = guard.session.clone() else {
                return json_error("not initialized");
            };
            (runtime, session, guard.token.clone())
        }
        Err(_) => return json_error("internal lock error"),
    };

    // First attempt, bounded by the resolve timeout.
    let result = runtime.block_on(async {
        tokio::time::timeout(RESOLVE_TIMEOUT, resolve_inner(&session, &track_id, quality))
            .await
            .map_err(|_| Error::deadline_exceeded("resolve timed out"))
    });

    // If the session was closed, reconnect once with the stored token and
    // retry a single time (aligns with the upstream audio.cjs reconnect behavior).
    let result = match result {
        Ok(json) => Ok(json),
        Err(first_error) => {
            if !session.is_invalid() {
                return finish_resolve(Err(first_error));
            }

            let Some(token) = token else {
                return finish_resolve(Err(first_error));
            };

            let rebuilt = runtime.block_on(connect_session(&token));
            match rebuilt {
                Ok(new_session) => {
                    if let Ok(mut guard) = STATE.lock() {
                        guard.session = Some(new_session.clone());
                    }
                    runtime
                        .block_on(async {
                            tokio::time::timeout(
                                RESOLVE_TIMEOUT,
                                resolve_inner(&new_session, &track_id, quality),
                            )
                            .await
                            .map_err(|_| Error::deadline_exceeded("resolve timed out"))
                        })
                }
                Err(_) => Err(first_error),
            }
        }
    };

    finish_resolve(result)
}

/// Resolve a track: metadata lookup -> preferred file -> audio key -> CDN URL
/// -> one-byte size probe.
async fn resolve_inner(
    session: &Session,
    track_id: &str,
    quality: c_int32,
) -> Result<String, Error> {
    let spotify_id = SpotifyId::from_base62(track_id)?;
    let uri = SpotifyUri::Track { id: spotify_id };
    let track = Track::get(session, &uri).await?;

    let preferred: &[AudioFileFormat] = match quality {
        1 => &[
            AudioFileFormat::OGG_VORBIS_320,
            AudioFileFormat::MP3_320,
            AudioFileFormat::MP3_256,
            AudioFileFormat::OGG_VORBIS_160,
            AudioFileFormat::MP3_160,
            AudioFileFormat::OGG_VORBIS_96,
            AudioFileFormat::MP3_96,
        ],
        _ => &[
            AudioFileFormat::OGG_VORBIS_160,
            AudioFileFormat::MP3_160,
            AudioFileFormat::OGG_VORBIS_96,
            AudioFileFormat::MP3_96,
            AudioFileFormat::MP3_256,
            AudioFileFormat::OGG_VORBIS_320,
            AudioFileFormat::MP3_320,
        ],
    };

    let file_id = preferred
        .iter()
        .find_map(|format| track.files.get(format).copied())
        .ok_or_else(|| Error::unavailable("no playable audio file for this track"))?;

    let audio_key = session.audio_key().request(spotify_id, file_id).await?;

    let cdn = CdnUrl::new(file_id).resolve_audio(session).await?;
    let url = cdn
        .try_get_urls()?
        .first()
        .copied()
        .ok_or_else(|| Error::unavailable("no CDN url"))?;

    let size = probe_file_size(session, url).await.unwrap_or(0);

    let key_hex: String = audio_key.0.iter().map(|b| format!("{b:02x}")).collect();

    let value = serde_json::json!({
        "url": url,
        "key": key_hex,
        "size": size,
    });
    Ok(value.to_string())
}

/// Probe the CDN with a 1-byte Range request and read the total size from the
/// `Content-Range` header. The bridge never downloads the audio body; this only
/// fetches response headers. A missing/unparseable header yields `Ok(0)`,
/// which the host can re-probe itself.
async fn probe_file_size(session: &Session, url: &str) -> Result<u64, Error> {
    let mut streamer = session.spclient().stream_from_cdn(url, 0, 1)?;
    // `IntoStream<ResponseFuture>` yields `Result<Response, hyper::Error>`, so
    // the inner result must be unwrapped a second time.
    let response = streamer
        .next()
        .await
        .ok_or_else(|| Error::unavailable("empty CDN response"))?
        .map_err(Error::from)?;

    let range = response
        .headers()
        .get(CONTENT_RANGE)
        .ok_or_else(|| Error::unavailable("missing Content-Range header"))?;
    let range_str = range.to_str()?;
    let slash = range_str
        .find('/')
        .ok_or_else(|| Error::unavailable("malformed Content-Range header"))?;
    let size: u64 = range_str[slash + 1..].parse()?;
    Ok(size)
}

#[no_mangle]
pub extern "C" fn folia_sp_free(s: *mut c_char) {
    if !s.is_null() {
        // Safety: pointer came from `CString::into_raw`.
        unsafe {
            drop(CString::from_raw(s));
        }
    }
}

#[no_mangle]
pub extern "C" fn folia_sp_shutdown() {
    if let Ok(mut guard) = STATE.lock() {
        if let Some(session) = guard.session.take() {
            session.shutdown();
        }
        guard.runtime = None;
        guard.token = None;
    }
}

/// Convert the final resolve result into a C-owned JSON string.
fn finish_resolve(result: Result<String, Error>) -> *mut c_char {
    match result {
        Ok(json) => match CString::new(json) {
            Ok(c_string) => c_string.into_raw(),
            Err(_) => json_error("internal encoding error"),
        },
        Err(e) => json_error(&e.to_string()),
    }
}

/// Build a `{"error":"..."}` JSON string. Never returns NULL unless the
/// allocator itself fails.
fn json_error(message: &str) -> *mut c_char {
    let body = serde_json::json!({ "error": message }).to_string();
    match CString::new(body) {
        Ok(c_string) => c_string.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

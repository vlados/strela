//! An app launched from Finder starts with 256 file descriptors, which a handful of
//! torrents can use up. Starting the engine has to raise that.

#![cfg(unix)]

use rlimit::Resource;
use strela_core::{Config, Engine};

#[test]
fn starting_the_engine_raises_the_open_files_limit() {
    let (_, hard) = Resource::NOFILE.get().unwrap();
    Resource::NOFILE.set(256, hard).unwrap();

    let dir = std::env::temp_dir().join(format!("strela-open-files-{}", std::process::id()));
    let _engine = Engine::start(Config {
        download_dir: dir.join("dl").to_string_lossy().into_owned(),
        data_dir: dir.join("data").to_string_lossy().into_owned(),
        enable_dht: false,
        enable_upnp: false,
        enable_lsd: false,
        enable_trackers: false,
        ..Default::default()
    })
    .unwrap();

    let (soft, _) = Resource::NOFILE.get().unwrap();
    let _ = std::fs::remove_dir_all(&dir);
    assert!(soft >= 10_000, "the limit is still {soft}");
}

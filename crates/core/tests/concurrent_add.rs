//! Several torrents opened at once (a multi-selection in Finder) reach the engine as
//! parallel `add` calls. Each of them has to end up as its own torrent.

use std::{collections::HashSet, path::Path, sync::Arc};

use serde_json::{Value, json};
use strela_core::{Config, Engine};

fn engine(root: &Path) -> Engine {
    let cfg: Config = serde_json::from_value(json!({
        "download_dir": root.join("dl"),
        "data_dir": root.join("data"),
        "listen_port": 0,
        "enable_dht": false,
        "enable_upnp": false,
        "enable_lsd": false,
        "enable_trackers": false,
    }))
    .unwrap();
    Engine::start(cfg).unwrap()
}

fn call(engine: &Engine, cmd: Value) -> Value {
    let reply: Value = serde_json::from_str(&engine.call(&cmd.to_string())).unwrap();
    assert_eq!(reply["ok"], true, "{cmd} failed: {reply}");
    reply["data"].clone()
}

#[test]
fn parallel_adds_all_land() {
    const COUNT: usize = 6;
    let root = std::env::temp_dir().join(format!("strela-test-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&root);
    std::fs::create_dir_all(root.join("src")).unwrap();

    let seeder = engine(&root.join("seeder"));
    let torrents: Vec<String> = (0..COUNT)
        .map(|i| {
            let file = root.join("src").join(format!("file-{i}.bin"));
            std::fs::write(&file, vec![i as u8; 300_000]).unwrap();
            let torrent = root.join(format!("{i}.torrent"));
            call(&seeder, json!({"cmd": "create", "path": file, "save_to": torrent}));
            torrent.to_string_lossy().into_owned()
        })
        .collect();

    let client = Arc::new(engine(&root.join("client")));
    let workers: Vec<_> = torrents
        .into_iter()
        .map(|source| {
            let client = client.clone();
            std::thread::spawn(move || {
                call(&client, json!({"cmd": "add", "source": source, "paused": true}))
            })
        })
        .collect();
    let ids: HashSet<u64> = workers
        .into_iter()
        .map(|w| w.join().unwrap()["id"].as_u64().unwrap())
        .collect();
    assert_eq!(ids.len(), COUNT, "every add must get its own torrent");

    let listed = call(&client, json!({"cmd": "snapshot"}))["torrents"]
        .as_array()
        .unwrap()
        .len();
    assert_eq!(listed, COUNT);

    call(&client, json!({"cmd": "shutdown"}));
    call(&seeder, json!({"cmd": "shutdown"}));
    let _ = std::fs::remove_dir_all(&root);
}

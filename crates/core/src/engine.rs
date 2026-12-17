use std::{
    collections::{HashMap, HashSet},
    net::{Ipv6Addr, SocketAddr},
    num::NonZeroU32,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
};

use anyhow::{Context, bail};
use librqbit::{
    AddTorrent, AddTorrentOptions, Api, CreateTorrentOptions, DhtSessionConfig, ListenerMode,
    ListenerOptions, Session, SessionOptions, SessionPersistenceConfig,
    api::TorrentIdOrHash,
    dht::DhtPersistenceConfig,
    limits::LimitsConfig,
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::sync::oneshot;

/// Everything the engine needs to boot. Unknown or missing fields fall back to defaults,
/// so the UI can send only what the user changed.
#[derive(Debug, Clone, Deserialize)]
#[serde(default)]
pub struct Config {
    /// Where torrents land unless a per-torrent folder is given.
    pub download_dir: String,
    /// Session state, fastresume data and the DHT routing table live here.
    pub data_dir: String,
    /// TCP (and uTP) port for incoming peers. 0 picks a random free port.
    pub listen_port: u16,
    pub enable_dht: bool,
    pub enable_upnp: bool,
    pub enable_lsd: bool,
    pub enable_utp: bool,
    pub enable_trackers: bool,
    /// Bytes per second, 0 means unlimited.
    pub download_limit_bps: u32,
    pub upload_limit_bps: u32,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            download_dir: String::new(),
            data_dir: String::new(),
            listen_port: 0,
            enable_dht: true,
            enable_upnp: true,
            enable_lsd: true,
            enable_utp: false,
            enable_trackers: true,
            download_limit_bps: 0,
            upload_limit_bps: 0,
        }
    }
}

#[derive(Debug, Deserialize)]
#[serde(tag = "cmd", rename_all = "snake_case")]
enum Command {
    Snapshot,
    Details {
        id: usize,
    },
    Peers {
        id: usize,
    },
    Add {
        /// Magnet link, http(s) URL, bare info hash or a path to a .torrent file.
        source: String,
        #[serde(default)]
        paused: bool,
        #[serde(default)]
        list_only: bool,
        output_folder: Option<String>,
        only_files: Option<Vec<usize>>,
        #[serde(default)]
        initial_peers: Vec<SocketAddr>,
        /// Lets the caller abort a slow magnet lookup with `cancel_add`.
        request_id: Option<String>,
    },
    CancelAdd {
        request_id: String,
    },
    Pause {
        id: usize,
    },
    Resume {
        id: usize,
    },
    Remove {
        id: usize,
        #[serde(default)]
        delete_files: bool,
    },
    SetFiles {
        id: usize,
        files: Vec<usize>,
    },
    SetLimits {
        download_bps: u32,
        upload_bps: u32,
    },
    Create {
        path: String,
        #[serde(default)]
        trackers: Vec<String>,
        name: Option<String>,
        /// If set, the .torrent file is written here.
        save_to: Option<String>,
    },
    Shutdown,
}

#[derive(Serialize)]
struct TorrentDto {
    id: usize,
    info_hash: String,
    name: Option<String>,
    output_folder: String,
    /// "initializing" | "live" | "paused" | "error"
    state: String,
    error: Option<String>,
    progress_bytes: u64,
    total_bytes: u64,
    uploaded_bytes: u64,
    finished: bool,
    down_bps: u64,
    up_bps: u64,
    eta_secs: Option<u64>,
    peers_live: u32,
    peers_connecting: u32,
    peers_seen: u32,
}

#[derive(Serialize)]
struct SessionDto {
    down_bps: u64,
    up_bps: u64,
    fetched_bytes: u64,
    uploaded_bytes: u64,
    peers_live: u32,
    uptime_secs: u64,
    dht_nodes: Option<usize>,
    listen_port: Option<u16>,
    download_limit_bps: u32,
    upload_limit_bps: u32,
}

pub struct Engine {
    rt: tokio::runtime::Runtime,
    api: Api,
    /// In-flight `add` calls that can still be cancelled, keyed by request id.
    pending_adds: Mutex<HashMap<String, oneshot::Sender<()>>>,
    /// The next torrent id to hand out, see `reserve_id`.
    next_id: Mutex<usize>,
}

fn nz(v: u32) -> Option<NonZeroU32> {
    NonZeroU32::new(v)
}

impl Engine {
    pub fn start(cfg: Config) -> anyhow::Result<Self> {
        if cfg.download_dir.is_empty() || cfg.data_dir.is_empty() {
            bail!("download_dir and data_dir are required");
        }
        // Apps started from Finder get 256 file descriptors. A few busy torrents use them
        // all up on peers, and then whatever else in the process opens a file fails, up to
        // the system's own drawing code, which aborts.
        #[cfg(unix)]
        if let Err(e) = librqbit::try_increase_nofile_limit() {
            eprintln!("cannot raise the open files limit: {e:#}");
        }

        let download_dir = PathBuf::from(&cfg.download_dir);
        let data_dir = PathBuf::from(&cfg.data_dir);
        std::fs::create_dir_all(&download_dir)
            .with_context(|| format!("cannot create {download_dir:?}"))?;
        std::fs::create_dir_all(data_dir.join("session"))
            .with_context(|| format!("cannot create {data_dir:?}"))?;

        // A torrent client is I/O bound: a handful of workers is plenty and keeps
        // the idle footprint small.
        let rt = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(4)
            .max_blocking_threads(8)
            .thread_name("strela")
            .enable_all()
            .build()?;

        let opts = SessionOptions {
            dht: cfg.enable_dht.then(|| DhtSessionConfig {
                bootstrap_addrs: None,
                port: None,
                persistence: Some(DhtPersistenceConfig {
                    dump_interval: None,
                    config_filename: Some(data_dir.join("dht.json")),
                }),
            }),
            disable_trackers: !cfg.enable_trackers,
            fastresume: true,
            persistence: Some(SessionPersistenceConfig::Json {
                folder: Some(data_dir.join("session")),
            }),
            listen: Some(ListenerOptions {
                mode: if cfg.enable_utp {
                    ListenerMode::TcpAndUtp
                } else {
                    ListenerMode::TcpOnly
                },
                listen_addr: (Ipv6Addr::UNSPECIFIED, cfg.listen_port).into(),
                enable_upnp_port_forwarding: cfg.enable_upnp,
                ..Default::default()
            }),
            ratelimits: LimitsConfig {
                download_bps: nz(cfg.download_limit_bps),
                upload_bps: nz(cfg.upload_limit_bps),
            },
            disable_local_service_discovery: !cfg.enable_lsd,
            ..Default::default()
        };

        let session = rt
            .block_on(Session::new_with_opts(download_dir, opts))
            .context("error starting the torrent session")?;
        let api = Api::new(session, None);
        Ok(Self {
            rt,
            api,
            pending_adds: Mutex::default(),
            next_id: Mutex::default(),
        })
    }

    /// Picks the id for a torrent that is about to be added. Left to itself the session
    /// derives it from what is already stored, so adds running in parallel all get the
    /// same id and every one but the first is answered with the first one's torrent.
    fn reserve_id(&self) -> usize {
        let in_use = self
            .api
            .session()
            .with_torrents(|torrents| torrents.map(|(id, _)| id + 1).max().unwrap_or(0));
        let mut next = self.next_id.lock().unwrap();
        let id = (*next).max(in_use);
        *next = id + 1;
        id
    }

    /// One JSON command in, one JSON envelope out: `{"ok":true,"data":…}` or
    /// `{"ok":false,"error":"…"}`. Never panics on bad input.
    pub fn call(&self, request: &str) -> String {
        let result = serde_json::from_str::<Command>(request)
            .context("invalid command")
            .and_then(|cmd| self.rt.block_on(self.dispatch(cmd)));
        envelope(result)
    }

    async fn dispatch(&self, cmd: Command) -> anyhow::Result<Value> {
        let api = &self.api;
        let session = api.session();
        Ok(match cmd {
            Command::Snapshot => json!({
                "torrents": self.torrents(),
                "session": self.session_stats(),
            }),
            Command::Details { id } => {
                let details = api.api_torrent_details(id.into()).map_err(api_err)?;
                let stats = api.api_stats_v1(id.into()).map_err(api_err)?;
                let mut v = serde_json::to_value(details)?;
                v["file_progress"] = json!(stats.file_progress);
                v
            }
            Command::Peers { id } => {
                // Not live (paused, still checking) simply means no peers.
                let Ok(snapshot) = api.api_peer_stats(id.into(), Default::default()) else {
                    return Ok(json!([]));
                };
                let mut peers: Vec<Value> = snapshot
                    .peers
                    .into_iter()
                    .map(|(addr, p)| {
                        json!({
                            "addr": addr,
                            "client": p.client_name,
                            "kind": p.conn_kind,
                            "state": p.state,
                            "fetched_bytes": p.counters.fetched_bytes,
                            "uploaded_bytes": p.counters.uploaded_bytes,
                        })
                    })
                    .collect();
                peers.sort_by_key(|p| std::cmp::Reverse(p["fetched_bytes"].as_u64()));
                Value::Array(peers)
            }
            Command::Add {
                source,
                paused,
                list_only,
                output_folder,
                only_files,
                initial_peers,
                request_id,
            } => {
                let add = parse_source(&source)?;
                let opts = AddTorrentOptions {
                    paused,
                    list_only,
                    // Required for resuming and seeding files that already exist.
                    overwrite: true,
                    output_folder,
                    only_files,
                    initial_peers: (!initial_peers.is_empty()).then_some(initial_peers),
                    preferred_id: (!list_only).then(|| self.reserve_id()),
                    ..Default::default()
                };
                let add_fut = api.api_add_torrent(add, Some(opts));
                let resp = match request_id {
                    None => add_fut.await.map_err(api_err)?,
                    Some(rid) => {
                        let (tx, rx) = oneshot::channel();
                        self.pending_adds.lock().unwrap().insert(rid.clone(), tx);
                        // Dropping the add future stops the metadata lookup.
                        let result = tokio::select! {
                            r = add_fut => r.map_err(api_err),
                            _ = rx => Err(anyhow::anyhow!("cancelled")),
                        };
                        self.pending_adds.lock().unwrap().remove(&rid);
                        result?
                    }
                };
                serde_json::to_value(resp)?
            }
            Command::CancelAdd { request_id } => {
                if let Some(tx) = self.pending_adds.lock().unwrap().remove(&request_id) {
                    let _ = tx.send(());
                }
                Value::Null
            }
            Command::Pause { id } => {
                api.api_torrent_action_pause(id.into())
                    .await
                    .map_err(api_err)?;
                Value::Null
            }
            Command::Resume { id } => {
                api.api_torrent_action_start(id.into())
                    .await
                    .map_err(api_err)?;
                Value::Null
            }
            Command::Remove { id, delete_files } => {
                let id: TorrentIdOrHash = id.into();
                if delete_files {
                    api.api_torrent_action_delete(id).await.map_err(api_err)?;
                } else {
                    api.api_torrent_action_forget(id).await.map_err(api_err)?;
                }
                Value::Null
            }
            Command::SetFiles { id, files } => {
                let files: HashSet<usize> = files.into_iter().collect();
                api.api_torrent_action_update_only_files(id.into(), &files)
                    .await
                    .map_err(api_err)?;
                Value::Null
            }
            Command::SetLimits {
                download_bps,
                upload_bps,
            } => {
                session.ratelimits.set_download_bps(nz(download_bps));
                session.ratelimits.set_upload_bps(nz(upload_bps));
                Value::Null
            }
            Command::Create {
                path,
                trackers,
                name,
                save_to,
            } => {
                let opts = CreateTorrentOptions {
                    name: name.as_deref(),
                    trackers,
                    piece_length: None,
                };
                let (torrent, handle) = session
                    .create_and_serve_torrent(Path::new(&path), opts)
                    .await
                    .map_err(api_err)?;
                if let Some(save_to) = &save_to {
                    let bytes = torrent.as_bytes()?;
                    tokio::fs::write(save_to, &bytes)
                        .await
                        .with_context(|| format!("cannot write {save_to:?}"))?;
                }
                json!({
                    "id": handle.id(),
                    "info_hash": torrent.info_hash().as_string(),
                    "magnet": torrent.as_magnet().to_string(),
                    "saved_to": save_to,
                })
            }
            Command::Shutdown => {
                session.stop().await;
                Value::Null
            }
        })
    }

    fn torrents(&self) -> Vec<TorrentDto> {
        let mut list: Vec<TorrentDto> = self.api.session().with_torrents(|torrents| {
            torrents
                .map(|(id, t)| {
                    let stats = t.stats();
                    let live = stats.live.as_ref();
                    let down_bps = live.map(|l| l.download_speed.as_bytes()).unwrap_or(0);
                    let remaining = stats.total_bytes.saturating_sub(stats.progress_bytes);
                    let peers = live.map(|l| &l.snapshot.peer_stats);
                    TorrentDto {
                        id,
                        info_hash: t.info_hash().as_string(),
                        name: t.name(),
                        output_folder: t.output_folder().to_string_lossy().into_owned(),
                        state: stats.state.to_string(),
                        eta_secs: (!stats.finished && down_bps > 0).then(|| remaining / down_bps),
                        down_bps,
                        up_bps: live.map(|l| l.upload_speed.as_bytes()).unwrap_or(0),
                        peers_live: peers.map(|p| p.live).unwrap_or(0),
                        peers_connecting: peers.map(|p| p.connecting).unwrap_or(0),
                        peers_seen: peers.map(|p| p.seen).unwrap_or(0),
                        error: stats.error,
                        progress_bytes: stats.progress_bytes,
                        total_bytes: stats.total_bytes,
                        uploaded_bytes: stats.uploaded_bytes,
                        finished: stats.finished,
                    }
                })
                .collect()
        });
        list.sort_by_key(|t| t.id);
        list
    }

    fn session_stats(&self) -> SessionDto {
        let session = self.api.session();
        let s = self.api.api_session_stats();
        let limits = session.ratelimits.get_config();
        SessionDto {
            down_bps: s.download_speed.as_bytes(),
            up_bps: s.upload_speed.as_bytes(),
            fetched_bytes: s.counters.fetched_bytes,
            uploaded_bytes: s.counters.uploaded_bytes,
            peers_live: s.peers.live,
            uptime_secs: s.uptime_seconds,
            dht_nodes: self
                .api
                .api_dht_stats()
                .ok()
                .map(|d| d.routing_table_size + d.routing_table_size_v6),
            listen_port: session.listen_addr().map(|a| a.port()),
            download_limit_bps: limits.download_bps.map(|v| v.get()).unwrap_or(0),
            upload_limit_bps: limits.upload_bps.map(|v| v.get()).unwrap_or(0),
        }
    }
}

fn parse_source(source: &str) -> anyhow::Result<AddTorrent<'static>> {
    let s = source.trim();
    let is_hash = s.len() == 40 && s.bytes().all(|b| b.is_ascii_hexdigit());
    if s.starts_with("magnet:") || s.starts_with("http://") || s.starts_with("https://") || is_hash
    {
        return Ok(AddTorrent::from_url(s.to_owned()));
    }
    let path = s.strip_prefix("file://").unwrap_or(s);
    let bytes = std::fs::read(path).with_context(|| format!("cannot read {path:?}"))?;
    Ok(AddTorrent::from_bytes(bytes))
}

fn api_err(e: librqbit::ApiError) -> anyhow::Error {
    anyhow::anyhow!("{e:#}")
}

pub(crate) fn envelope(result: anyhow::Result<Value>) -> String {
    match result {
        Ok(data) => json!({ "ok": true, "data": data }),
        Err(e) => json!({ "ok": false, "error": format!("{e:#}") }),
    }
    .to_string()
}

/// Keeps the session alive for the lifetime of the process.
pub(crate) type SharedEngine = Arc<Engine>;

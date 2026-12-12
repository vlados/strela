//! Headless driver for the engine, used for scripting and tests.
//!
//!   strela-cli '<config json>'
//!
//! Then one JSON command per line on stdin; each response is printed on its own line.
//! A line of the form `sleep <seconds>` just waits. EOF shuts the session down.

use std::io::{BufRead, Write};

use strela_core::{Config, Engine};

fn main() -> anyhow::Result<()> {
    let cfg_json = std::env::args()
        .nth(1)
        .ok_or_else(|| anyhow::anyhow!("usage: strela-cli '<config json>'"))?;
    let cfg: Config = serde_json::from_str(&cfg_json)?;
    let engine = Engine::start(cfg)?;

    let stdout = std::io::stdout();
    for line in std::io::stdin().lock().lines() {
        let line = line?;
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        if let Some(secs) = line.strip_prefix("sleep ") {
            std::thread::sleep(std::time::Duration::from_secs_f64(secs.trim().parse()?));
            continue;
        }
        let mut out = stdout.lock();
        writeln!(out, "{}", engine.call(line))?;
        out.flush()?;
    }
    engine.call(r#"{"cmd":"shutdown"}"#);
    Ok(())
}

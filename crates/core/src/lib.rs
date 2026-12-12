//! Strela core: a thin, UI-agnostic layer over librqbit.
//!
//! The whole surface is "JSON command in, JSON out" (see [`Engine::call`]), exposed to
//! native shells through three C functions in [`ffi`].

mod engine;
pub mod ffi;

pub use engine::{Config, Engine};

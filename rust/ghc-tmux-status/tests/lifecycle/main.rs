/*!
 * Status line lifecycle: renderer commits fenced by loader generations, the theme
 * bootstrap, the loader at its real boundary, folded status refreshes, concurrent
 * status off, snapshot cache witnesses, and the renderer hooks the loader installs
 * with their in-server gates.
 */

#[path = "../common/mod.rs"]
mod common;

mod bootstrap;
mod client_hooks;
mod fence;
mod hook_gates;
mod loader;
mod refresh;
mod status_off;
mod support;
mod witness;

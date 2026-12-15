/*!
 * Session navigation: the shell wrappers around the renderer's session commands,
 * focus and swap in the renderer, the landing policy for displaced clients, and
 * the session prompt bindings.
 */

#[path = "../common/mod.rs"]
mod common;

mod focus;
mod landing;
mod prompt;
mod support;
mod swap;
mod wrapper;

/*!
 * The status scheduler: the renderer's scheduler tick (transported snapshots,
 * owned session-state publication, claims and leases), the status driver's lock
 * and fault handling, and the publication handoff between driver and renderer.
 */

#[path = "../common/mod.rs"]
mod common;

mod claim;
mod driver_fault;
mod driver_lock;
mod handoff;
mod owned_publication;
mod snapshot;
mod support;

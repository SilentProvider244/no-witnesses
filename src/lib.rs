//! No Witnesses: hands the script to VISE and passes the settings from PengVIn's mod menu on to it.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::atomic::{AtomicBool, AtomicI64, AtomicU64, Ordering::Relaxed};

use pengvin_mod::config::ConfigId;
use pengvin_mod::events::EVENT_EXCLUDE_SELF;
use pengvin_mod::{Host, NativeMod, declare_mod};
use vise_bridge::ViseBridgeMod;

/// The script may load after us, so the settings are sent again now and then.
const RESEND_MS: u64 = 2000;

struct NoWitnesses {
    host: Host,
    bridge: ViseBridgeMod,
    enabled: AtomicBool,
    sight: AtomicI64,
    bodies: AtomicBool,
    cameras: AtomicBool,
    talk: AtomicBool,
    hide: AtomicBool,
    log: AtomicBool,
    since_ms: AtomicU64,
}

impl NoWitnesses {
    fn send(&self) {
        let payload = payload(
            self.enabled.load(Relaxed),
            self.sight.load(Relaxed),
            self.bodies.load(Relaxed),
            self.cameras.load(Relaxed),
            self.talk.load(Relaxed),
            self.hide.load(Relaxed),
            self.log.load(Relaxed),
        );
        let _ = self
            .host
            .events()
            .emit("vise:emit_event", &payload, EVENT_EXCLUDE_SELF);
    }
}

fn payload(
    enabled: bool,
    sight: i64,
    bodies: bool,
    cameras: bool,
    talk: bool,
    hide: bool,
    log: bool,
) -> String {
    format!(
        r#"{{"name":"no_witnesses:config","payload":{{"enabled":{enabled},"sight":{sight},"bodies":{bodies},"cameras":{cameras},"talk":{talk},"hide":{hide},"log":{log}}}}}"#
    )
}

/// # Safety
/// `user` is the address of the mod, which outlives its settings.
unsafe fn with(user: usize, f: impl FnOnce(&NoWitnesses)) {
    if user != 0 {
        let _ = catch_unwind(AssertUnwindSafe(|| {
            // SAFETY: see above.
            let this = unsafe { &*(user as *const NoWitnesses) };
            f(this);
            this.send();
        }));
    }
}
unsafe extern "C" fn on_enabled(user: usize, _: ConfigId, v: bool) {
    // SAFETY: registered with the address of the mod.
    unsafe { with(user, |m| m.enabled.store(v, Relaxed)) }
}
unsafe extern "C" fn on_sight(user: usize, _: ConfigId, v: i64) {
    // SAFETY: registered with the address of the mod.
    unsafe { with(user, |m| m.sight.store(v, Relaxed)) }
}
unsafe extern "C" fn on_bodies(user: usize, _: ConfigId, v: bool) {
    // SAFETY: registered with the address of the mod.
    unsafe { with(user, |m| m.bodies.store(v, Relaxed)) }
}
unsafe extern "C" fn on_cameras(user: usize, _: ConfigId, v: bool) {
    // SAFETY: registered with the address of the mod.
    unsafe { with(user, |m| m.cameras.store(v, Relaxed)) }
}
unsafe extern "C" fn on_talk(user: usize, _: ConfigId, v: bool) {
    // SAFETY: registered with the address of the mod.
    unsafe { with(user, |m| m.talk.store(v, Relaxed)) }
}
unsafe extern "C" fn on_hide(user: usize, _: ConfigId, v: bool) {
    // SAFETY: registered with the address of the mod.
    unsafe { with(user, |m| m.hide.store(v, Relaxed)) }
}
unsafe extern "C" fn on_log(user: usize, _: ConfigId, v: bool) {
    // SAFETY: registered with the address of the mod.
    unsafe { with(user, |m| m.log.store(v, Relaxed)) }
}

impl NativeMod for NoWitnesses {
    fn init(host: Host) -> Result<Self, String> {
        Ok(Self {
            host,
            bridge: ViseBridgeMod::build(host, "no-witnesses", None, None, Some("scripts"), None),
            enabled: AtomicBool::new(true),
            sight: AtomicI64::new(50),
            bodies: AtomicBool::new(true),
            cameras: AtomicBool::new(true),
            talk: AtomicBool::new(true),
            hide: AtomicBool::new(true),
            log: AtomicBool::new(false),
            since_ms: AtomicU64::new(RESEND_MS),
        })
    }

    fn register(&self, host: Host) -> Result<(), String> {
        let user = std::ptr::from_ref(self) as usize;
        let cfg = host.config();
        if let Some(id) = cfg.register_bool(
            "enabled",
            "No Witnesses",
            "Quiet kills that nobody sees bring no wanted level: silenced weapon, knife or hands.",
            true,
            Some(on_enabled),
            user,
        ) {
            self.enabled.store(cfg.get_bool(id), Relaxed);
        }
        if let Some(id) = cfg.register_int(
            "sight",
            "How far officers see (m)",
            "Other people see 70% as far. Walls and looking the other way always count.",
            50,
            20,
            100,
            5,
            Some(on_sight),
            user,
        ) {
            self.sight.store(cfg.get_int(id), Relaxed);
        }
        if let Some(id) = cfg.register_bool(
            "bodies",
            "Officers find bodies",
            "An officer who finds a body calls it in, and officers nearby search the place.",
            true,
            Some(on_bodies),
            user,
        ) {
            self.bodies.store(cfg.get_bool(id), Relaxed);
        }
        if let Some(id) = cfg.register_bool(
            "cameras",
            "Cameras count",
            "A working security camera that sees you is a witness. Shoot it first to stay unknown.",
            true,
            Some(on_cameras),
            user,
        ) {
            self.cameras.store(cfg.get_bool(id), Relaxed);
        }
        if let Some(id) = cfg.register_bool(
            "talk",
            "Threaten or bribe witnesses",
            "Aim at a witness up close, or walk up without aiming and offer money, before they call it in.",
            true,
            Some(on_talk),
            user,
        ) {
            self.talk.store(cfg.get_bool(id), Relaxed);
        }
        if let Some(id) = cfg.register_bool(
            "hide",
            "Hide bodies",
            "A body in a shut boot or in water is never found. Whoever sees you carry it is a witness.",
            true,
            Some(on_hide),
            user,
        ) {
            self.hide.store(cfg.get_bool(id), Relaxed);
        }
        if let Some(id) = cfg.register_bool(
            "log",
            "Detailed log",
            "Writes every decision to vise.log.",
            false,
            Some(on_log),
            user,
        ) {
            self.log.store(cfg.get_bool(id), Relaxed);
        }
        self.bridge.register_bridge();
        Ok(())
    }

    fn tick(&self, _frame: u32, dt: f64, player_ready: bool) {
        if !player_ready {
            return;
        }
        let ms = if dt.is_finite() && dt > 0.0 { (dt * 1000.0) as u64 } else { 0 };
        if self.since_ms.fetch_add(ms, Relaxed) + ms >= RESEND_MS {
            self.since_ms.store(0, Relaxed);
            self.send();
        }
    }

    fn shutdown(&self) {
        self.bridge.shutdown_bridge();
    }
}

declare_mod!(NoWitnesses);

#[cfg(test)]
mod tests {
    #[test]
    fn payload_is_valid_json() {
        assert_eq!(
            super::payload(true, 50, true, true, true, true, false),
            r#"{"name":"no_witnesses:config","payload":{"enabled":true,"sight":50,"bodies":true,"cameras":true,"talk":true,"hide":true,"log":false}}"#
        );
    }
}

//! Gasho's proof of concept for moving Gasho.Mobile to gpui-mobile.
//!
//! One screen built from EGPUI's components, to check on a phone what the
//! port would rely on:
//!
//! - Japanese text (EGPUI's Geist has no Japanese glyphs, so they come from
//!   the system's fallback fonts) and emoji;
//! - EGPUI's icons, which GPUI resolves through the app's `AssetSource`
//!   (`egpui::Assets`). On iOS that needs
//!   `ios::ffi::set_app_callback_with_assets`; the `no-assets` feature starts
//!   the app without it;
//! - typing Japanese with the system IME into EGPUI's `TextInput`
//!   (composition, then commit);
//! - the process's memory, refreshed every second.

use std::time::Duration;

use egpui::{ActiveTheme, Button, ButtonVariant, Icon, IconName, TextInput};
use gpui::{
    div, prelude::*, px, relative, App, Context, Entity, FocusHandle, SharedString, Window,
    WindowOptions,
};

/// Lines of Japanese that mix the scripts a chat app shows.
const JAPANESE: [&str; 4] = [
    "吾輩は猫である。名前はまだ無い。",
    "ひらがな・カタカナ・漢字・ﾊﾝｶｸ・全角ＡＢＣ",
    "約物：、。「」『』（）〜！？…",
    "混在：Claude が README.md を 3 行直しました",
];

/// Emoji with skin tones, flags, ZWJ sequences and a variation selector.
const EMOJI: &str = "😀 🎉 👍🏽 🇯🇵 👨‍👩‍👧 ❤️ 🍣 🧑‍💻";

/// Icons served by `egpui::Assets`; blank when the app has no asset source.
const ICONS: [IconName; 6] = [
    IconName::Search,
    IconName::Check,
    IconName::Send,
    IconName::Sparkles,
    IconName::Save,
    IconName::Cpu,
];

struct Poc {
    focus: FocusHandle,
    input: Entity<TextInput>,
    sent: Vec<SharedString>,
    memory: SharedString,
}

impl Poc {
    fn new(window: &mut Window, cx: &mut Context<Self>) -> Self {
        let focus = cx.focus_handle();
        window.focus(&focus, cx);
        let input =
            cx.new(|cx| TextInput::new(window, cx).placeholder("ここに日本語を入力（IME で変換）"));

        // Refresh the memory line every second, and log it every 10 seconds so
        // that logcat and the simulator's console have it too.
        cx.spawn(async move |this, cx| {
            let mut tick = 0u32;
            loop {
                cx.background_executor().timer(Duration::from_secs(1)).await;
                let text = memory_text();
                if tick % 10 == 0 {
                    log::info!("gasho-poc memory: {text}");
                }
                tick += 1;
                let updated = this.update(cx, |this, cx| {
                    this.memory = text.into();
                    cx.notify();
                });
                if updated.is_err() {
                    break;
                }
            }
        })
        .detach();

        log::info!(
            "gasho-poc started: platform={} assets={}",
            platform_name(),
            if assets_registered() {
                "egpui::Assets"
            } else {
                "none"
            }
        );

        Self {
            focus,
            input,
            sent: Vec::new(),
            memory: memory_text().into(),
        }
    }

    fn send(&mut self, cx: &mut Context<Self>) {
        let value = self.input.read(cx).value().trim().to_string();
        if value.is_empty() {
            return;
        }
        log::info!(
            "gasho-poc sent: {value:?} ({} chars)",
            value.chars().count()
        );
        self.sent.push(value.into());
        self.input.update(cx, |input, cx| input.clear(cx));
        cx.notify();
    }
}

fn section(title: &'static str, cx: &App) -> gpui::Div {
    let theme = cx.theme();
    div().flex().flex_col().gap_2().child(
        div()
            .text_size(px(13.))
            .text_color(theme.text_muted)
            .child(title),
    )
}

impl Render for Poc {
    fn render(&mut self, _window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme().clone();
        let top_inset = if cfg!(target_os = "android") { 40. } else { 8. };

        let japanese = JAPANESE.iter().fold(section("日本語", cx), |el, line| {
            el.child(div().child(*line))
        });

        let emoji = section("絵文字", cx).child(div().text_size(px(28.)).child(EMOJI));

        let icons = section("アイコン（egpui::Assets から）", cx).child(
            div().flex().flex_row().gap_4().children(
                ICONS
                    .iter()
                    .map(|name| Icon::new(*name).size(px(24.)).color(theme.text_primary)),
            ),
        );

        let input = section("入力（送信で下に足す）", cx)
            .child(egpui::form::Input::new(&self.input).left_icon(Icon::new(IconName::Search)))
            .child(
                div()
                    .flex()
                    .flex_row()
                    .gap_2()
                    .child(
                        Button::new("send")
                            .label("送信")
                            .left_icon(Icon::new(IconName::Send).size(px(16.)).color(gpui::white()))
                            .on_click(cx.listener(|this, _, _, cx| this.send(cx))),
                    )
                    .when(cfg!(target_os = "ios"), |row| {
                        // Until a focused input opens the keyboard on iOS
                        // (itsbalamurali/gpui-mobile#113), open it by hand.
                        row.child(
                            Button::new("keyboard")
                                .label("キーボード")
                                .variant(ButtonVariant::Secondary)
                                .on_click(|_, _, _| gpui_mobile::show_keyboard()),
                        )
                    }),
            )
            .children(
                self.sent
                    .iter()
                    .enumerate()
                    .map(|(i, text)| div().child(format!("{}. {text}", i + 1))),
            );

        let memory = section("メモリー", cx).child(
            div()
                .font_family(theme.font_mono.clone())
                .text_size(px(13.))
                .child(self.memory.clone()),
        );

        let about = section("この画面", cx).child(
            div()
                .text_size(px(13.))
                .text_color(theme.text_secondary)
                .child(format!(
                    "{} ・ gpui-mobile ・ egpui 0.3.3 ・ asset source: {}",
                    platform_name(),
                    if assets_registered() {
                        "egpui::Assets"
                    } else {
                        "なし"
                    }
                )),
        );

        let root = div()
            .size_full()
            .bg(theme.bg)
            .text_color(theme.text_primary)
            .font_family(theme.font_sans.clone())
            .line_height(relative(1.5))
            .child(
                div().id("scroll").size_full().overflow_y_scroll().child(
                    div()
                        .w_full()
                        .flex()
                        .flex_col()
                        .gap_6()
                        .pt(px(top_inset))
                        .px_5()
                        .pb_10()
                        .child(
                            div()
                                .text_size(px(22.))
                                .font_weight(gpui::FontWeight::SEMIBOLD)
                                .child("Gasho × gpui-mobile PoC"),
                        )
                        .child(japanese)
                        .child(emoji)
                        .child(icons)
                        .child(input)
                        .child(memory)
                        .child(about),
                ),
            );
        egpui::focus::root(root, &self.focus, cx)
    }
}

fn platform_name() -> &'static str {
    if cfg!(target_os = "ios") {
        "iOS"
    } else if cfg!(target_os = "android") {
        "Android"
    } else {
        "host"
    }
}

/// Whether this build gives GPUI `egpui::Assets`. Android always does;
/// iOS does unless built with the `no-assets` feature.
fn assets_registered() -> bool {
    !(cfg!(target_os = "ios") && cfg!(feature = "no-assets"))
}

/// The process's memory as the platform counts it.
fn memory_text() -> String {
    #[cfg(target_os = "android")]
    {
        // VmRSS and VmHWM (the peak) from the kernel, as `dumpsys meminfo` and
        // the low-memory killer see the process.
        if let Ok(status) = std::fs::read_to_string("/proc/self/status") {
            let field = |name: &str| {
                status
                    .lines()
                    .find_map(|line| line.strip_prefix(name))
                    .map(|value| value.trim().to_string())
                    .unwrap_or_else(|| "?".into())
            };
            return format!("RSS {} ・ peak {}", field("VmRSS:"), field("VmHWM:"));
        }
    }
    #[cfg(target_os = "ios")]
    {
        // phys_footprint is what Xcode's memory gauge shows and what jetsam
        // limits.
        if let Some((footprint, peak_rss)) = ios_memory() {
            return format!(
                "footprint {:.1} MB ・ peak RSS {:.1} MB",
                footprint as f64 / 1_048_576.,
                peak_rss as f64 / 1_048_576.
            );
        }
    }
    "?".into()
}

#[cfg(target_os = "ios")]
fn ios_memory() -> Option<(u64, u64)> {
    /// The start of `task_vm_info_data_t` from `<mach/task_info.h>`, up to
    /// `phys_footprint` (the "rev1" layout).
    #[repr(C)]
    #[derive(Default)]
    struct TaskVmInfo {
        virtual_size: u64,
        region_count: i32,
        page_size: i32,
        resident_size: u64,
        resident_size_peak: u64,
        device: u64,
        device_peak: u64,
        internal: u64,
        internal_peak: u64,
        external: u64,
        external_peak: u64,
        reusable: u64,
        reusable_peak: u64,
        purgeable_volatile_pmap: u64,
        purgeable_volatile_resident: u64,
        purgeable_volatile_virtual: u64,
        compressed: u64,
        compressed_peak: u64,
        compressed_lifetime: u64,
        phys_footprint: u64,
    }
    const TASK_VM_INFO: u32 = 22;
    let mut info = TaskVmInfo::default();
    let mut count = (std::mem::size_of::<TaskVmInfo>() / std::mem::size_of::<u32>()) as u32;
    // SAFETY: `info` is a buffer of `count` natural_t's; the kernel writes at
    // most that many.
    #[allow(deprecated)] // libc points to the `mach2` crate for these
    let result = unsafe {
        libc::task_info(
            libc::mach_task_self(),
            TASK_VM_INFO,
            &mut info as *mut TaskVmInfo as libc::task_info_t,
            &mut count,
        )
    };
    (result == 0).then_some((info.phys_footprint, info.resident_size_peak))
}

fn open_main_window(cx: &mut App) {
    egpui::init(cx);
    cx.set_global(egpui::Theme::light());
    cx.open_window(WindowOptions::default(), |window, cx| {
        cx.new(|cx| Poc::new(window, cx))
    })
    .detach_and_log_err(cx);
    cx.activate(true);
}

// ── Android ──────────────────────────────────────────────────────────────────

#[cfg(target_os = "android")]
#[unsafe(no_mangle)]
fn android_main(app: android_activity::AndroidApp) {
    android_logger::init_once(
        android_logger::Config::default()
            .with_max_level(log::LevelFilter::Info)
            .with_tag("gasho-poc"),
    );
    gpui_mobile::android::jni::install_panic_hook();

    let _platform = gpui_mobile::android::jni::init_platform(&app);
    let Some(shared) = gpui_mobile::android::jni::shared_platform() else {
        log::error!("gasho-poc: shared_platform() returned None");
        return;
    };
    gpui::Application::with_platform(shared.into_rc())
        .with_assets(egpui::Assets)
        .run(open_main_window);
}

// ── iOS ──────────────────────────────────────────────────────────────────────

/// Writes `log` records to stderr, which `xcrun simctl launch --console` and
/// Xcode's console show.
#[cfg(target_os = "ios")]
struct StderrLogger;

#[cfg(target_os = "ios")]
impl log::Log for StderrLogger {
    fn enabled(&self, metadata: &log::Metadata) -> bool {
        metadata.level() <= log::Level::Info
    }
    fn log(&self, record: &log::Record) {
        if self.enabled(record.metadata()) {
            eprintln!(
                "[{}] {}: {}",
                record.level(),
                record.target(),
                record.args()
            );
        }
    }
    fn flush(&self) {}
}

/// Called by `App.swift` before `gpui_ios_run_demo`.
#[cfg(target_os = "ios")]
#[unsafe(no_mangle)]
pub extern "C" fn gpui_ios_register_app() {
    let _ = log::set_logger(&StderrLogger).map(|()| log::set_max_level(log::LevelFilter::Info));
    std::panic::set_hook(Box::new(|info| eprintln!("gasho-poc PANIC: {info}")));

    #[cfg(not(feature = "no-assets"))]
    gpui_mobile::ios::ffi::set_app_callback_with_assets(egpui::Assets, Box::new(open_main_window));
    #[cfg(feature = "no-assets")]
    gpui_mobile::ios::ffi::set_app_callback(Box::new(open_main_window));
}

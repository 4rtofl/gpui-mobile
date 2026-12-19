# Gasho の PoC：gpui-mobile の上の EGPUI

Gasho.Mobile を Kotlin Multiplatform から gpui-mobile に移せるかを、実機で確かめるための画面です。upstream には出しません（`poc/egpui` の枝だけにあります）。

1 つの画面で、移したときに頼るものを確かめます。

- 日本語の文と絵文字。EGPUI の Geist には日本語の字形が無いので、OS のフォントで補われるかを見ます。
- EGPUI のアイコン。GPUI はアイコンを、アプリの `AssetSource`（`egpui::Assets`）から読みます。iOS では `ios::ffi::set_app_callback_with_assets` が要ります。`no-assets` の feature を付けると、これを使わずに起動します。
- EGPUI の `TextInput` への日本語の入力。IME で変換し、確定した文字が「送信」で下の一覧に入るかを見ます。iOS では、入力欄に触れてもキーボードが出ません（itsbalamurali/gpui-mobile#113 で直す途中）。そのため、「キーボード」のボタンを置いています。
- プロセスのメモリー。1 秒ごとに更新します。Android は `/proc/self/status` の VmRSS と VmHWM、iOS は `phys_footprint`（Xcode のメモリーの表示と同じ値）です。

## CI

`poc/**` の枝に push すると、`.github/workflows/poc.yml` が動きます。

- Android：arm64-v8a と x86_64 の APK を作り、x86_64 のエミュレーター（API 34）で起動して、画面・`dumpsys meminfo`・logcat を残します。APK は `gasho-poc-android-apk` の artifact です。実機には、この APK を入れます。
- iOS：シミュレーター向けに 2 回ビルドします（asset source あり・なし）。それぞれ起動して、画面・`footprint`・コンソールを残します。

## 手元で作る

Android（Android SDK・NDK・`cargo-ndk` が要ります）：

```sh
cd poc
cargo ndk -t arm64-v8a -P 31 -o android/gradle/app/src/main/jniLibs build --release
cd android/gradle && ./gradlew assembleDebug
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

iOS（macOS・Xcode・XcodeGen が要ります）：

```sh
cd poc/ios && xcodegen generate && open GashoPoc.xcodeproj
```

実機で動かすには、Xcode で署名のチームを選びます。

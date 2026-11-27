# MangaFlow — Статус сборки iOS IPA

- **Готовый файл IPA**: `dist/MangaFlow.ipa` (1.30 МБ)
- **Сборка CI**: https://github.com/yvav6243-cmd/-/actions/runs/45866139221 (`conclusion: success`)
- **Бинарный файл**: `Payload/MangaFlow.app/MangaFlow` (2.45 МБ, 64-bit Mach-O `0xfeedfacf`, `CPU_TYPE_ARM64` `0x0100000c`, `MH_EXECUTE`)
- **Платформа и SDK**: `iphoneos` (`iphoneos18.5`), `MinimumOSVersion: 17.0`, `UIDeviceFamily: [1]` (iPhone), `Configuration: Release`
- **Bundle ID**: `com.mangaflow.reader`, версия `1.1.0 (1)`, регион по умолчанию `ru`
- **Иконка и Launch Screen**: скомпилированы в `Assets.car` + `AppIcon60x60@2x.png` + `UILaunchScreen` (`LaunchBackgroundColor`, `LaunchIcon`)
- **Статус подписи**: **Не подписан** (`_CodeSignature` отсутствует, так как не передавались сертификат Apple `.p12` и `.mobileprovision`). Перед установкой на iPhone подписывается вашим Apple ID в Sideloadly / AltStore / SideStore.

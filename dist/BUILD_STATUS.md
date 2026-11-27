# MangaFlow — Статус сборки iOS IPA

- **Готовый файл IPA**: `dist/MangaFlow.ipa` (1.52 МБ / `1 596 032` байт)
- **Версия**: `1.3.0 (3)`, Bundle ID: `com.mangaflow.reader`, регион по умолчанию: `ru`
- **Сборка CI**: https://github.com/yvav6243-cmd/-/actions/runs/45977672600 (`conclusion: success`, commit `6f0f905`)
- **Юнит-тесты Xcode (iPhone 16 Simulator)**: **26 / 26 пройдены** (`MangaFlowCoreTests`, `ChapterDeduplicationTests`, `TitleLocalizationTests`)
- **Бинарный файл**: `Payload/MangaFlow.app/MangaFlow` (3.03 МБ, 64-bit Mach-O `0xfeedfacf`, `CPU_TYPE_ARM64` `0x0100000c`, `MH_EXECUTE`)
- **Платформа и SDK**: `iphoneos` (`iphoneos18.5`), `MinimumOSVersion: 17.0`, `UIDeviceFamily: [1]` (iPhone), `Configuration: Release`
- **Иконка и Launch Screen**: скомпилированы в `Assets.car` + `UILaunchScreen` (`LaunchBackgroundColor`, `LaunchIcon`)
- **Ключевые обновления в v1.3.0**:
  - Дизайн iOS 27 (Liquid Glass) и расширенный 4-провайдерный поиск (Shikimori, MangaDex, AniList, Jikan/MAL)
  - Дедупликация глав с выбором команды перевода, запоминанием команды по умолчанию и сохранением прогресса между командами
  - Обновлённый список глав с поиском, сортировкой (новые / старые / непрочитанные) и кнопкой «Обновить»
  - Полная пагинация каталога глав (`limit=500`, без обрезки на 2000 главах, ретраи, поддержка `erotica`, диагностика неполных каталогов)
  - Строгая локализация названий и метаданных (`1. Русский → 2. Английский → 3. Оригинал`) для манги, манхвы и маньхуа
  - Читалка (`MangaFlow/Features/Reader/`) сохранена полностью без изменений
- **Статус подписи**: **Не подписан** (`_CodeSignature` отсутствует, так как не переданы сертификат Apple `.p12` и `.mobileprovision`). Перед установкой на iPhone подписывается вашим Apple ID в Sideloadly / AltStore / SideStore.

# Lorvex · משימות Apple

<!-- code-atlas-live-sync-20261221 -->
## קטלוג חי לענף הנוכחי (`integration/lorvex-final-c301f032-20261207`)

- **מאגר:** `davidpovarsky/lorvex` · **ענף:** `integration/lorvex-final-c301f032-20261207` · **בסיס מסונכרן:** `193c74e2c5d5` · **תאריך סנכרון:** `2026-12-21`
- **סה״כ נתיבים במעקב (אחרי ניקיון):** `4,091` · **תיקיות קוד:** `57`
- **קבצי הקטלוג החי:** [תיקיות מימוש](.github/code-atlas/current/MODULES.md) · [עץ מלא](.github/code-atlas/current/TREE.txt) · [מפתח נתיבים](.github/code-atlas/current/paths.tsv) · [הצהרות קוד](.github/code-atlas/current/symbols.tsv)
- **כללי נקיות וראיות:** [`EVIDENCE_ARCHIVE.md`](EVIDENCE_ARCHIVE.md) · [`.github/workflows/evidence-hygiene-guard.yml`](.github/workflows/evidence-hygiene-guard.yml)

### עץ ברמה העליונה (integration/lorvex-final-c301f032-20261207)

```text
  .claude-plugin/  (1)
  .github/  (15)
  .gitignore
  AGENTS.md
  CLAUDE.md
  CODE_ATLAS.md
  CONTRIBUTING.md
  EVIDENCE_ARCHIVE.md
  HanlinSDK.lock.json
  LICENSE
  PRIVACY.md
  README.md
  ROADMAP.md
  SECURITY.md
  apps/  (3745)
  bridge/  (4)
  cloud/  (169)
  cloudkit/  (3)
  docs/  (93)
  plugins/  (14)
  schema/  (27)
  spec/  (8)
```

### התפלגות נתיבים (integration/lorvex-final-c301f032-20261207)

| סוג משוער | כמות | דוגמאות |
|---|---:|---|
| מימוש | 1336 | `apps/apple/Sources/LorvexApple/App/AppDelegate.swift` · `apps/apple/Sources/LorvexApple/App/LorvexAppCommands.swift` |
| בדיקות | 1083 | `apps/apple/Tests/Fixtures/BackupFormat/v1-single-file.json` · `apps/apple/Tests/Fixtures/BackupFormat/v1-zip-lists.json` |
| שירותים וליבה | 534 | `apps/apple/Sources/LorvexApple/Stores/AppSettingsCalendarIDPersistence.swift` · `apps/apple/Sources/LorvexApple/Stores/AppSettingsKeys.swift` |
| מסכים וממשק | 358 | `apps/apple/Sources/LorvexApple/App/LorvexUIPreview.swift` · `apps/apple/Sources/LorvexApple/App/LorvexUIPreviewCalendarStops.swift` |
| משאבים ונכסים | 274 | `.claude-plugin/marketplace.json` · `.gitignore` |
| תיעוד | 266 | `AGENTS.md` · `CLAUDE.md` |
| מודלים וחוזים | 194 | `apps/apple/Sources/LorvexApple/Stores/OpenAtLoginModel.swift` · `apps/apple/Sources/LorvexApple/Stores/QuickCaptureModel.swift` |
| בנייה וכלים | 46 | `.github/ISSUE_TEMPLATE/bug_report.yml` · `.github/ISSUE_TEMPLATE/config.yml` |
<!-- /code-atlas-live-sync-20261221 -->

[תיקיות מימוש](.github/code-atlas/MODULES.md) · [עץ מלא](.github/code-atlas/TREE.txt) · [מפתח נתיבים](.github/code-atlas/paths.tsv) · [הצהרות נבחרות](.github/code-atlas/symbols.tsv)

**בחירת גרסה** · המדריך להלן מתייחס לענף ברירת המחדל `main`. לפני עריכה השוו את ענף העבודה ואת מזהה הגרסה. המפה מתעדת את מבנה הפרויקט ואינה מעניקה הרשאות כתיבה.

**davidpovarsky/lorvex** · [עץ הגרסה](https://github.com/davidpovarsky/lorvex/tree/05e0808a210fe29ce9f5daeefe150bb944db5636/) · 3,550 נתיבים

`main` · `05e0808a210fe29ce9f5daeefe150bb944db5636`

מקור ההשוואה — [boyugou/lorvex](https://github.com/boyugou/lorvex/tree/5c3c443b07455de8976dc2d9789f550a2416f0ac) · 5c3c443b07455de8976dc2d9789f550a2416f0ac

## משימה לדוגמה · שדה חדש בכרטיס משימה

| תפקיד | מקום בעץ | דוגמה או הצהרה | השוואת הדוגמה |
|---|---|---|---|
| מודל | [`apps/apple/Sources/LorvexCore/Models`](https://github.com/davidpovarsky/lorvex/tree/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexCore/Models) | [`apps/apple/Sources/LorvexCore/Models/ListModels.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexCore/Models/ListModels.swift) [ListCatalogSnapshot](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexCore/Models/ListModels.swift#L3) | זהה למקור |
| שירותים | [`apps/apple/Sources/LorvexCore/Services`](https://github.com/davidpovarsky/lorvex/tree/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexCore/Services) | [`apps/apple/Sources/LorvexCore/Services/FocusFilterStore.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexCore/Services/FocusFilterStore.swift) [FocusFilterStore](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexCore/Services/FocusFilterStore.swift#L13) | זהה למקור |
| מצב | [`apps/apple/Sources/LorvexApple/Stores`](https://github.com/davidpovarsky/lorvex/tree/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexApple/Stores) | [`apps/apple/Sources/LorvexApple/Stores/AppStore.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexApple/Stores/AppStore.swift) [AppStore](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexApple/Stores/AppStore.swift#L11) | נתיב משותף שהשתנה |
| מסכים | [`apps/apple/Sources/LorvexApple/Views`](https://github.com/davidpovarsky/lorvex/tree/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexApple/Views) | [`apps/apple/Sources/LorvexApple/Views/TodayView.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexApple/Views/TodayView.swift) [TodayView](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexApple/Views/TodayView.swift#L4) | נתיב משותף שהשתנה |
| בדיקות | [`apps/apple/Tests`](https://github.com/davidpovarsky/lorvex/tree/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Tests) | [`apps/apple/Tests/LorvexAppleTests/MobileTests.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Tests/LorvexAppleTests/MobileTests.swift) [mobileTabsPromotePrimaryDailySurfaces](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Tests/LorvexAppleTests/MobileTests.swift#L6) | זהה למקור |

בחרו יעד מה־Package.swift של apps/apple. בדקו אם השדה נצרך גם בנייד ובווידג׳ט. ל־core יש עץ נפרד, השוו חברות ביעד לפני שינוי.

## איפה משלבים שינוי

| תפקיד | מקום בעץ | דוגמה או הצהרה | השוואת הדוגמה |
|---|---|---|---|
| לקוח נייד | [`apps/apple/Sources/LorvexMobile`](https://github.com/davidpovarsky/lorvex/tree/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexMobile) | [`apps/apple/Sources/LorvexMobile/MobileStore.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexMobile/MobileStore.swift) [MobileStore](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexMobile/MobileStore.swift#L10) | נתיב משותף שהשתנה |
| סנכרון | [`apps/apple/Sources/LorvexCloudSync`](https://github.com/davidpovarsky/lorvex/tree/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexCloudSync) | [`apps/apple/Sources/LorvexCloudSync/CloudSyncHex.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexCloudSync/CloudSyncHex.swift) [CloudSyncHex](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexCloudSync/CloudSyncHex.swift#L3) | זהה למקור |
| תצוגת ווידג׳ט | [`apps/apple/Sources/LorvexWidgetViews`](https://github.com/davidpovarsky/lorvex/tree/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexWidgetViews) | [`apps/apple/Sources/LorvexWidgetViews/LorvexWidgetView.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexWidgetViews/LorvexWidgetView.swift) [LorvexWidgetView](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexWidgetViews/LorvexWidgetView.swift#L4) | זהה למקור |
| פעולות | [`apps/apple/Sources/LorvexSystemIntents`](https://github.com/davidpovarsky/lorvex/tree/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexSystemIntents) | [`apps/apple/Sources/LorvexSystemIntents/IntentDateText.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexSystemIntents/IntentDateText.swift) [IntentDateText](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexSystemIntents/IntentDateText.swift#L13) | זהה למקור |
| שעון | [`apps/apple/Sources/LorvexWatch`](https://github.com/davidpovarsky/lorvex/tree/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexWatch) | [`apps/apple/Sources/LorvexWatch/LorvexWatchStore.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexWatch/LorvexWatchStore.swift) [LorvexWatchStore](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexWatch/LorvexWatchStore.swift#L15) | נתיב משותף שהשתנה |

הטבלה מתארת סדר בדיקה מומלץ. הדוגמאות בתיקיות הן נקודות עיון. התאימו את השינוי למחלקה או לממשק הקיימים לאחר בדיקת הקריאות והבעלות.

## לפני כתיבה ובדיקות

1. בדקו את הענף ואת השינויים המקומיים. קראו את הוראות המאגר והוראות התיקיות החלות על הקובץ. 
2. השוו את שורות היעד למקור ולהיסטוריה. שמרו את קוד המקור ואת החוזים הקיימים. הרחבה מקומית שייכת לשכבת הפורק. נתיב חדש או שונה אינו הוכחת בעלות.
3. ודאו שהקובץ נכלל ביעד, בחבילה או ברישום הנכון. [`apps/apple/Package.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Package.swift) · [`apps/apple/core/Package.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/core/Package.swift)
4. התחילו בבדיקה הקרובה לפעולה, שחזרו את המקרה המקורי והוסיפו מקרה גבול. [`apps/apple/Tests`](https://github.com/davidpovarsky/lorvex/tree/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Tests) · [`apps/apple/script/test_bump_build.py`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/script/test_bump_build.py) · [`apps/apple/script/test_lib_ipa_build.py`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/script/test_lib_ipa_build.py) · [`apps/apple/script/test_quality_gates.py`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/script/test_quality_gates.py) · [`apps/apple/script/test_github_release.py`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/script/test_github_release.py)
5. ודאו שההפרש כולל רק את השינוי שלכם. תעדו גרסה, קבצים ובדיקות בפועל.

```sh
git status --short --branch
git rev-parse HEAD
git log -5 --oneline -- "apps/apple/Sources/LorvexCore/Models"
git diff --check
```

## עץ ברמה העליונה

```text
  .claude-plugin/  (1)
  .github/  (8)
  apps/  (3443)
  cloudkit/  (3)
  docs/  (51)
  plugins/  (9)
  schema/  (19)
  spec/  (8)
```

## אינדקס לפי שמות ונתיבים

| סוג משוער | כמות | דוגמאות |
|---|---:|---|
| בנייה וכלים | 85 | [`cloudkit/deploy-schema.sh`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/cloudkit/deploy-schema.sh) · [`apps/apple/Package.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Package.swift) |
| מימוש נוסף | 1061 | [`apps/apple/Sources/LorvexCloudSync/CloudSyncHex.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexCloudSync/CloudSyncHex.swift) · [`apps/apple/Sources/LorvexSystemIntents/IntentDateText.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexSystemIntents/IntentDateText.swift) |
| מסכים ותצוגה | 228 | [`apps/apple/Sources/LorvexMobile/MobileCaptureView.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexMobile/MobileCaptureView.swift) · [`apps/apple/Sources/LorvexWatch/LorvexWatchRootView.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexWatch/LorvexWatchRootView.swift) |
| מצב ובקרים | 140 | [`apps/apple/Sources/LorvexMobile/MobileStore.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexMobile/MobileStore.swift) · [`apps/apple/Sources/LorvexWatch/LorvexWatchStore.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexWatch/LorvexWatchStore.swift) |
| אחסון ונתונים | 18 | [`apps/apple/script/verify_migration_ladder.py`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/script/verify_migration_ladder.py) · [`apps/apple/script/verify_sqlite_portability.py`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/script/verify_sqlite_portability.py) |
| ניווט ופעולות | 105 | [`apps/apple/script/extract_app_intents_metadata.py`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/script/extract_app_intents_metadata.py) · [`apps/apple/Sources/LorvexMobile/MobileNavigation.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexMobile/MobileNavigation.swift) |
| שירותים וגישור | 271 | [`apps/apple/Sources/LorvexCore/Services/SwiftLorvexCoreService.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexCore/Services/SwiftLorvexCoreService.swift) · [`schema/migrations/002_retire_custom_sync_transport.sql`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/schema/migrations/002_retire_custom_sync_transport.sql) |
| מודלים וחוזים | 89 | [`apps/apple/Sources/LorvexCore/Models/ListModels.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexCore/Models/ListModels.swift) · [`apps/apple/Sources/LorvexCore/Models/TaskModels.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Sources/LorvexCore/Models/TaskModels.swift) |
| רכיבי ממשק | 119 | [`apps/apple/script/verify_design_tokens.py`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/script/verify_design_tokens.py) · [`apps/apple/script/verify_codesign_entitlements.py`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/script/verify_codesign_entitlements.py) |
| בדיקות | 1045 | [`apps/apple/Tests/LorvexAppleTests/MobileTests.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Tests/LorvexAppleTests/MobileTests.swift) · [`apps/apple/Tests/LorvexAppleTests/HandoffTests.swift`](https://github.com/davidpovarsky/lorvex/blob/05e0808a210fe29ce9f5daeefe150bb944db5636/apps/apple/Tests/LorvexAppleTests/HandoffTests.swift) |

העץ משקף את גרסת המקור שלפני הוספת המדריך. הסיווג האוטומטי הוא כלי איתור. סימוני ההצהרות נלקחו מסריקה טקסטואלית של קובצי מפתח לפי מזהה Git. היקף הבדיקות במדריך הוא המלצה בלבד.

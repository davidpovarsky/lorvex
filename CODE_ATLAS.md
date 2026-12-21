# lorvex · מפת קוד וקטלוג מאגר

<!-- code-atlas-live-sync-20261221 -->
## קטלוג חי לענף הנוכחי (`feature/today-environment-e36a1ad1`)

- **מאגר:** `davidpovarsky/lorvex` · **ענף:** `feature/today-environment-e36a1ad1` · **בסיס מסונכרן:** `1304da504051` · **תאריך סנכרון:** `2026-12-21`
- **סה״כ נתיבים במעקב (אחרי ניקיון):** `4,092` · **תיקיות קוד:** `58`
- **קבצי הקטלוג החי:** [תיקיות מימוש](.github/code-atlas/current/MODULES.md) · [עץ מלא](.github/code-atlas/current/TREE.txt) · [מפתח נתיבים](.github/code-atlas/current/paths.tsv) · [הצהרות קוד](.github/code-atlas/current/symbols.tsv)
- **כללי נקיות וראיות:** [`EVIDENCE_ARCHIVE.md`](EVIDENCE_ARCHIVE.md) · [`.github/workflows/evidence-hygiene-guard.yml`](.github/workflows/evidence-hygiene-guard.yml)

### עץ ברמה העליונה (feature/today-environment-e36a1ad1)

```text
  .claude-plugin/  (1)
  .github/  (15)
  .gitignore
  AGENTS.md
  CLAUDE.md
  CONTRIBUTING.md
  EVIDENCE_ARCHIVE.md
  HanlinSDK.lock.json
  LICENSE
  PRIVACY.md
  README.md
  ROADMAP.md
  SECURITY.md
  apps/  (3747)
  bridge/  (4)
  cloud/  (169)
  cloudkit/  (3)
  docs/  (93)
  plugins/  (14)
  schema/  (27)
  spec/  (8)
```

### התפלגות נתיבים (feature/today-environment-e36a1ad1)

| סוג משוער | כמות | דוגמאות |
|---|---:|---|
| מימוש | 1337 | `apps/apple/Sources/LorvexApple/App/AppDelegate.swift` · `apps/apple/Sources/LorvexApple/App/LorvexAppCommands.swift` |
| בדיקות | 1083 | `apps/apple/Tests/Fixtures/BackupFormat/v1-single-file.json` · `apps/apple/Tests/Fixtures/BackupFormat/v1-zip-lists.json` |
| שירותים וליבה | 534 | `apps/apple/Sources/LorvexApple/Stores/AppSettingsCalendarIDPersistence.swift` · `apps/apple/Sources/LorvexApple/Stores/AppSettingsKeys.swift` |
| מסכים וממשק | 358 | `apps/apple/Sources/LorvexApple/App/LorvexUIPreview.swift` · `apps/apple/Sources/LorvexApple/App/LorvexUIPreviewCalendarStops.swift` |
| משאבים ונכסים | 274 | `.claude-plugin/marketplace.json` · `.gitignore` |
| תיעוד | 266 | `AGENTS.md` · `CLAUDE.md` |
| מודלים וחוזים | 194 | `apps/apple/Sources/LorvexApple/Stores/OpenAtLoginModel.swift` · `apps/apple/Sources/LorvexApple/Stores/QuickCaptureModel.swift` |
| בנייה וכלים | 46 | `.github/ISSUE_TEMPLATE/bug_report.yml` · `.github/ISSUE_TEMPLATE/config.yml` |
<!-- /code-atlas-live-sync-20261221 -->

## לפני כתיבה ובדיקות

1. בדקו את הענף ואת השינויים המקומיים (`git status --short --branch` ו־`git rev-parse HEAD`).
2. קראו את `AGENTS.md` / `CLAUDE.md` ואת `EVIDENCE_ARCHIVE.md` לפני הוספת קבצים.
3. שמרו על הפרדת Upstream/Downstream; אל תשמרו ראיות, לוגים או `.xcresult` בתוך המאגר (שמרו תחת `/mnt/development/projects/agent-evidence/lorvex/` או `.reports/`).
4. ודאו שכל קובץ קוד חדש רשום ב־`Package.swift` / `.xcodeproj` / מניפסט הבנייה המתאים.

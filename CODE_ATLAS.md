# lorvex · מפת קוד וקטלוג מאגר

<!-- code-atlas-live-sync-20261221 -->
## קטלוג חי לענף הנוכחי (`feat/lorvex-live-visual-workspace-5ddbb-20261204`)

- **מאגר:** `davidpovarsky/lorvex` · **ענף:** `feat/lorvex-live-visual-workspace-5ddbb-20261204` · **בסיס מסונכרן:** `3c9e60c081a4` · **תאריך סנכרון:** `2026-12-21`
- **סה״כ נתיבים במעקב (אחרי ניקיון):** `3,834` · **תיקיות קוד:** `54`
- **קבצי הקטלוג החי:** [תיקיות מימוש](.github/code-atlas/current/MODULES.md) · [עץ מלא](.github/code-atlas/current/TREE.txt) · [מפתח נתיבים](.github/code-atlas/current/paths.tsv) · [הצהרות קוד](.github/code-atlas/current/symbols.tsv)
- **כללי נקיות וראיות:** [`EVIDENCE_ARCHIVE.md`](EVIDENCE_ARCHIVE.md) · [`.github/workflows/evidence-hygiene-guard.yml`](.github/workflows/evidence-hygiene-guard.yml)

### עץ ברמה העליונה (feat/lorvex-live-visual-workspace-5ddbb-20261204)

```text
  .claude-plugin/  (1)
  .github/  (14)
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
  apps/  (3579)
  bridge/  (4)
  cloud/  (125)
  cloudkit/  (3)
  docs/  (53)
  plugins/  (14)
  schema/  (22)
  spec/  (8)
```

### התפלגות נתיבים (feat/lorvex-live-visual-workspace-5ddbb-20261204)

| סוג משוער | כמות | דוגמאות |
|---|---:|---|
| מימוש | 1262 | `apps/apple/Sources/LorvexApple/App/AppDelegate.swift` · `apps/apple/Sources/LorvexApple/App/LorvexAppCommands.swift` |
| בדיקות | 1020 | `apps/apple/Tests/Fixtures/BackupFormat/v1-single-file.json` · `apps/apple/Tests/Fixtures/BackupFormat/v1-zip-lists.json` |
| שירותים וליבה | 514 | `apps/apple/Sources/LorvexApple/Stores/AppSettingsCalendarIDPersistence.swift` · `apps/apple/Sources/LorvexApple/Stores/AppSettingsKeys.swift` |
| מסכים וממשק | 341 | `apps/apple/Sources/LorvexApple/App/LorvexUIPreview.swift` · `apps/apple/Sources/LorvexApple/App/LorvexUIPreviewCalendarStops.swift` |
| משאבים ונכסים | 259 | `.claude-plugin/marketplace.json` · `.gitignore` |
| תיעוד | 216 | `AGENTS.md` · `CLAUDE.md` |
| מודלים וחוזים | 182 | `apps/apple/Sources/LorvexApple/Stores/OpenAtLoginModel.swift` · `apps/apple/Sources/LorvexApple/Stores/QuickCaptureModel.swift` |
| בנייה וכלים | 40 | `.github/ISSUE_TEMPLATE/bug_report.yml` · `.github/ISSUE_TEMPLATE/config.yml` |
<!-- /code-atlas-live-sync-20261221 -->

## לפני כתיבה ובדיקות

1. בדקו את הענף ואת השינויים המקומיים (`git status --short --branch` ו־`git rev-parse HEAD`).
2. קראו את `AGENTS.md` / `CLAUDE.md` ואת `EVIDENCE_ARCHIVE.md` לפני הוספת קבצים.
3. שמרו על הפרדת Upstream/Downstream; אל תשמרו ראיות, לוגים או `.xcresult` בתוך המאגר (שמרו תחת `/mnt/development/projects/agent-evidence/lorvex/` או `.reports/`).
4. ודאו שכל קובץ קוד חדש רשום ב־`Package.swift` / `.xcodeproj` / מניפסט הבנייה המתאים.
